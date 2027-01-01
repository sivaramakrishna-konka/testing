# Day 2 — Computer resources

**Why this chapter:** half of what we measure is "how much of the machine is being used". You need to
know what CPU, memory, disk and network actually are, and what "full" means for each.

---

## 1. The four resources

| Resource | What it is | Hospital picture | When it runs out |
|---|---|---|---|
| **CPU** (processor) | does the calculations; measured in **cores** | the doctors | work waits in line → everything gets **slow** |
| **Memory** (RAM) | fast short-term storage for running programs; measured in MiB / GiB | beds in the ward | programs get **killed** or crash |
| **Disk** (storage) | long-term storage for files and databases | the records room | writes fail, databases stop |
| **Network** | moves data between machines; measured in bytes per second | corridors and phones | requests time out, data is lost |

Units: 1 KiB = 1024 bytes, 1 MiB = 1024 KiB, 1 GiB = 1024 MiB. "500m" CPU in Kubernetes = half a core.

## 2. Process, container, pod

- A **process** is one running program (e.g. the cart-service program while it runs).
- An **operating system (OS)**, like Linux, shares the CPU, memory, disk and network between processes.
- A **container** is a process (or a few) packaged with everything it needs and **isolated**: it sees
  its own files and network, and can be **limited** in how much CPU and memory it may use.
- In Kubernetes, a **pod** is one or more containers that run together; a **node** is a machine that runs pods.

```
node (machine): 4 CPU cores, 16 GiB memory
 ├── pod cart-service      container: limit 128 MiB memory
 ├── pod order-service     container: limit 768 MiB memory
 └── pod postgres          container: limit 512 MiB memory
```

## 3. Requests and limits (Kubernetes)

| Word | Meaning |
|---|---|
| **request** | what a container is *promised*; used to decide which node it fits on |
| **limit** | the most it may use |

What happens at the limit is different per resource — remember this, it explains many incidents:

| At the limit of… | What happens | Name |
|---|---|---|
| **CPU** | the container is slowed down (it must wait for its turn) | **throttling** → higher latency |
| **memory** | the kernel kills the container instantly | **OOMKilled** (Out Of Memory) → restart |

## 4. Utilisation, saturation, errors

Three ways to describe how "busy" a resource is:

| Word | Meaning | Hospital picture | Example |
|---|---|---|---|
| **Utilisation** | how much of it is in use, as % | 8 of 10 beds used = 80% | CPU 75% |
| **Saturation** | extra work that is **waiting** because it is full | patients waiting in the corridor | 20 requests queued; CPU throttling |
| **Errors** | the resource failing | a broken X-ray machine | disk write errors, network packets dropped |

Utilisation 100% is not always bad (a busy CPU is doing work). **Saturation is the real warning**:
it means work is waiting.

## 5. Memory: two things people confuse

- **Used memory** of a machine includes **cache**: Linux keeps recently read files in spare memory to
  be fast, and gives it back when programs need it. So "free" memory looks low but "**available**"
  memory is what matters.
- For containers we watch the **working set**: memory the container really needs right now. When the
  working set reaches the limit → OOMKilled.

## 6. Common resource problems and how they look

| Problem | What you notice |
|---|---|
| **Memory leak**: a program keeps memory it no longer needs | memory climbs slowly for hours → OOMKilled → restart → climbs again (a "saw-tooth") |
| **CPU throttling** | CPU flat at the limit, latency goes up |
| **Disk full** | database stops writing, errors appear, sometimes the whole node misbehaves |
| **Noisy neighbour** | one pod uses a lot, others on the same node get slow |
| **Too much traffic** | CPU and latency rise together with requests per second |

---

## Say it in your own words

1. What happens to a container that hits its CPU limit? And its memory limit?
2. What is the difference between utilisation and saturation? Which one is the stronger warning?
3. Why can a Linux machine show "almost no free memory" and still be fine?
4. What does a memory leak look like on a graph over a day?

## Words you learned

CPU, core, memory (RAM), disk, network, MiB/GiB, process, operating system, container, pod, node,
request, limit, throttling, OOMKilled, utilisation, saturation, cache, available memory, working set,
memory leak, noisy neighbour
