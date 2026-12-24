# Security: discussion points

Security beyond the CI/CD checks already agreed (see NOTES.md → CI/CD).
**Status: to be discussed later.** Nothing here is decided yet.
It builds up across the phases: basics on the Docker host, advanced parts on Kubernetes.

## 1. Identity and access
- **App users:** the app handles logins itself, or a separate identity server
  (single sign-on, OAuth2 / OpenID Connect) as many companies use?
- **Service to service:** trust because they share a network, or every call proves who it is
  (tokens, or mutual TLS where both sides verify each other)?
- **People:** who can access clusters and clouds, with what rights (read-only vs admin,
  personal vs shared accounts)?

## 2. Secrets
- Docker phase used GitLab variables. On Kubernetes: learn a proper secrets store
  (vault-type tool, or the cloud's own secrets service)?
- GitOps (Flux, Argo CD) keeps everything in git: secrets must be encrypted before they go into git.
- Rotation: change passwords and keys regularly without downtime. Practise it?

## 3. Network
- HTTPS everywhere with real certificates and automatic renewal?
- Network rules inside the cluster (e.g. only the order service may reach the order database).
- Web application firewall in front of the app?
- Private clusters (no public Kubernetes API), or keep it simpler?

## 4. Running containers
- Rules at deploy time: no root containers, read-only file systems, resource limits, signed images only.
- Runtime threat detection: alert on suspicious activity inside a running container
  (shell opened, unexpected file changes).

## 5. Data
- Encryption of databases, backups, and traffic to them.
- Personal data: mask emails/IDs in logs; practise "delete my data".
- Least-privilege database users: one per service, only the rights it needs.

## 6. The application itself
- Protection against the classic web attacks (OWASP Top 10).
- Rate limiting.
- Audit trail (who did what, when).
- Fraud check (unusual trading patterns).

## 7. Audit and compliance
- Cloud audit logs (who changed what in AWS / Azure).
- Security benchmark checks for clusters.
- The clouds' own security dashboards.

## 8. Practising
- Attack scenarios from SCENARIOS.md section 11 (brute force, stolen token, leaked secret, ...).
- Incident response drills: detect → contain → fix → write up what happened.

## Questions for the user
1. Which areas matter most, or all of them (as with failure scenarios)?
2. Mirror how the organisation does security, or treat it as free learning?
3. Depth: understand and use the tools, or also attack your own system to test it
   (ethical hacking against your own lab)?
