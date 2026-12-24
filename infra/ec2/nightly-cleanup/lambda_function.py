"""
ec2-lab nightly cleanup (AWS Lambda, triggered by EventBridge Scheduler).

Deletes the lab machines you forgot to delete, the way `lab -> Delete` does:
  1. find running instances tagged Role=docker-host / gitlab-runner
  2. skip any tagged KeepAlive=always, or KeepAlive=once (the tag is removed, so it's one night only)
  3. remove their GitLab runners (only if a GitLab token is stored in SSM; optional)
  4. delete Route53 A records pointing at their public or private IPs
  5. cancel their persistent Spot requests (if any), terminate them, then delete their security groups (removing the runner->docker SSH rule first)

Invoke with {"dry_run": true} to only report what would be deleted.

Environment:
  ROLES               comma-separated Role tag values (default: docker-host,gitlab-runner)
  ZONE_ID             Route53 hosted zone to clean (empty = skip DNS)
  INCLUDE_STOPPED     "true" = also delete stopped instances (default false: stopped = kept on purpose)
  GITLAB_TOKEN_PARAM  SSM SecureString with a GitLab token (scope manage_runner); empty/missing = skip
"""
import json
import logging
import os
import time
import urllib.error
import urllib.request

import boto3
from botocore.exceptions import ClientError

log = logging.getLogger()
log.setLevel(logging.INFO)

ec2 = boto3.client("ec2")
route53 = boto3.client("route53")
ssm = boto3.client("ssm")

ROLES = [r.strip() for r in os.environ.get("ROLES", "docker-host,gitlab-runner").split(",") if r.strip()]
ZONE_ID = os.environ.get("ZONE_ID", "").replace("/hostedzone/", "")
INCLUDE_STOPPED = os.environ.get("INCLUDE_STOPPED", "false").lower() == "true"
GITLAB_TOKEN_PARAM = os.environ.get("GITLAB_TOKEN_PARAM", "")


def handler(event, context):
    dry_run = bool((event or {}).get("dry_run"))
    states = ["pending", "running"] + (["stopping", "stopped"] if INCLUDE_STOPPED else [])

    targets, kept = [], []
    pages = ec2.get_paginator("describe_instances").paginate(Filters=[
        {"Name": "tag:Role", "Values": ROLES},
        {"Name": "instance-state-name", "Values": states},
    ])
    for page in pages:
        for res in page["Reservations"]:
            for inst in res["Instances"]:
                tags = {t["Key"]: t["Value"] for t in inst.get("Tags", [])}
                keep = tags.get("KeepAlive", "").lower()
                item = {"id": inst["InstanceId"], "name": tags.get("Name", "?"), "keep": keep,
                        "public_ip": inst.get("PublicIpAddress"), "private_ip": inst.get("PrivateIpAddress"),
                        "vpc": inst.get("VpcId"), "tags": tags,
                        "spot_request": inst.get("SpotInstanceRequestId")}
                (kept if keep in ("once", "always", "true", "yes") else targets).append(item)

    summary = {
        "dry_run": dry_run,
        "delete": [f'{t["name"]} ({t["id"]})' for t in targets],
        "keep": [f'{k["name"]} ({k["id"]}, KeepAlive={k["keep"]})' for k in kept],
    }
    log.info("plan: %s", json.dumps(summary))
    if dry_run:
        return summary

    # KeepAlive=once protects one night only: remove the tag now.
    for k in kept:
        if k["keep"] == "once":
            ec2.delete_tags(Resources=[k["id"]], Tags=[{"Key": "KeepAlive"}])
            log.info("kept %s tonight; removed KeepAlive=once", k["id"])

    if not targets:
        log.info("nothing to delete")
        return summary

    unregister_gitlab_runners(targets)
    remove_dns(targets)

    # A persistent Spot request would launch a replacement after terminate: cancel it first.
    spot_requests = [t["spot_request"] for t in targets if t["spot_request"]]
    if spot_requests:
        ec2.cancel_spot_instance_requests(SpotInstanceRequestIds=spot_requests)
        log.info("cancelled spot requests %s", spot_requests)

    ids = [t["id"] for t in targets]
    ec2.terminate_instances(InstanceIds=ids)
    log.info("terminating %s", ids)
    ec2.get_waiter("instance_terminated").wait(InstanceIds=ids, WaiterConfig={"Delay": 10, "MaxAttempts": 40})
    log.info("terminated %s", ids)

    delete_security_groups(targets)
    return summary


def unregister_gitlab_runners(targets):
    token = None
    if GITLAB_TOKEN_PARAM:
        try:
            token = ssm.get_parameter(Name=GITLAB_TOKEN_PARAM, WithDecryption=True)["Parameter"]["Value"]
        except ClientError as e:
            log.info("no GitLab token (%s); runners stay in GitLab until the next `lab` register cleans them",
                     e.response["Error"]["Code"])
    if not token:
        return
    for t in targets:
        url = t["tags"].get("GitLabUrl", "https://gitlab.com").rstrip("/")
        runner_ids = {v for k, v in t["tags"].items() if k.startswith("GitLabRunner") and v.isdigit()}
        for rid in sorted(runner_ids):
            req = urllib.request.Request(f"{url}/api/v4/runners/{rid}", method="DELETE",
                                         headers={"PRIVATE-TOKEN": token})
            try:
                with urllib.request.urlopen(req, timeout=15) as resp:
                    log.info("deleted GitLab runner #%s (HTTP %s)", rid, resp.status)
            except urllib.error.HTTPError as e:
                log.warning("GitLab runner #%s: HTTP %s", rid, e.code)
            except Exception as e:  # network trouble must not stop the cleanup
                log.warning("GitLab runner #%s: %s", rid, e)


def remove_dns(targets):
    if not ZONE_ID:
        return
    ips = {ip for t in targets for ip in (t["public_ip"], t["private_ip"]) if ip}
    changes = []
    for page in route53.get_paginator("list_resource_record_sets").paginate(HostedZoneId=ZONE_ID):
        for rr in page["ResourceRecordSets"]:
            values = [r["Value"] for r in rr.get("ResourceRecords", [])]
            if rr["Type"] == "A" and len(values) == 1 and values[0] in ips:
                changes.append({"Action": "DELETE", "ResourceRecordSet": rr})
    if changes:
        route53.change_resource_record_sets(HostedZoneId=ZONE_ID, ChangeBatch={
            "Comment": "ec2-lab nightly cleanup", "Changes": changes})
        log.info("deleted DNS records: %s", [c["ResourceRecordSet"]["Name"] for c in changes])


def delete_security_groups(targets):
    for t in targets:
        name = f'{t["name"]}-sg'
        groups = ec2.describe_security_groups(Filters=[
            {"Name": "vpc-id", "Values": [t["vpc"]]}, {"Name": "group-name", "Values": [name]}])["SecurityGroups"]
        for sg in groups:
            sg_id = sg["GroupId"]
            # Rules in other groups that point at this one block its deletion.
            refs = ec2.describe_security_groups(
                Filters=[{"Name": "ip-permission.group-id", "Values": [sg_id]}])["SecurityGroups"]
            for ref in refs:
                for perm in ref["IpPermissions"]:
                    pairs = [p for p in perm.get("UserIdGroupPairs", []) if p["GroupId"] == sg_id]
                    if pairs:
                        p = {k: v for k, v in perm.items() if k in ("IpProtocol", "FromPort", "ToPort")}
                        p["UserIdGroupPairs"] = [{"GroupId": sg_id}]
                        ec2.revoke_security_group_ingress(GroupId=ref["GroupId"], IpPermissions=[p])
                        log.info("removed rule for %s from %s", name, ref["GroupId"])
            for attempt in range(6):                  # network interfaces can take a moment to detach
                try:
                    ec2.delete_security_group(GroupId=sg_id)
                    log.info("deleted security group %s (%s)", name, sg_id)
                    break
                except ClientError as e:
                    if e.response["Error"]["Code"] != "DependencyViolation" or attempt == 5:
                        log.warning("could not delete %s (%s): %s", name, sg_id, e)
                        break
                    time.sleep(10)
