# Performance engineering labs

Twelve hands-on labs on your own RailShack cluster. Each one is a real production problem: you see a symptom, collect evidence, prove the cause and fix it.

**Only run these on your own practice cluster.** They break things on purpose. `reset` undoes all of them.

## Before each session

1. Deploy with **Black Friday unticked**. That mode adds artificial CPU work and spoils your baseline.
2. In CloudShell: `aws eks update-kubeconfig --name railshack --region ap-south-1`
3. Open Grafana → Dashboards → RailShack, set the range to *Last 15 minutes*.
4. Start traffic: `bash labs/lab.sh load 10 20m`

In CloudShell the scripts are in `~/app`: run `cd ~/app && git pull` first.

## The method (use it every time)

1. **Symptom:** what do users feel, since when, and how many of them?
2. **Scope:** which endpoint and which service? *(Command Center)*
3. **Trace:** where does the time go? *(Logs & traces)*
4. **Resource:** CPU, memory, pods, database? *(Service deep dive, Data layer, Kubernetes)*
5. **Hypothesis:** what would prove it wrong? Check that first.
6. **Fix, then measure again** against the baseline.

Write down your evidence for each lab **before** you open the answer.

## Level 1: know the system

### Lab 1 · Follow one booking
Book a ticket in the web app. In Explore → Tempo run `{ name="POST /api/booking/book" }` and open the trace.
- Which service takes the most time **itself**, not counting the services it waits for?
- Which calls run one after another, and which run in parallel? Compare with a search: `{ name="GET /api/search/trains" }`.
- Draw the service map. Which services would stop a booking if they failed?

<details><summary>Answer</summary>

`booking` calls its services one after another, so their times add up. `search` calls `trains`, `schedules` and `stations` in parallel, so only the slowest of those counts. A booking fails without, for example, `auth`, `user-profile`, `passengers`, `kyc`, `routes`, `fares`, `seat-allocation`, `payment-gateway` or `pnr`. It survives without `offers`, `insurance`, `invoices`, `ticket-pdf` or `notifications`.
</details>

### Lab 2 · Baseline and Little's Law
With 10 users running, record requests/second, error rate, P50, P95 and P99 for `frontend`, `search` and `booking`.
- Why is P99 so far from P50?
- Little's Law: **users = throughput × (response time + think time)**. The script pauses 0.2 to 0.7 seconds, 0.45 on average, between loops. Does your measured throughput fit?

<details><summary>Answer</summary>

Most loops only search, and about 15% also book, so the slow tail is mostly bookings. Use **loops** per second, not requests per second, in Little's Law: one loop can send one, two or three requests. k6 prints `iterations` at the end. Keep these numbers, because every later lab is compared with them.
</details>

## Level 2: debug one problem

### Lab 3 · "Search is slow" — `start 3`
Find the responsible service **without** looking at `search` logs first.

<details><summary>Answer</summary>

`fares` waits 800 ms on every request (`LATENCY_MS`). `search` and `booking` both look slow, but they are victims: in the trace their time is spent waiting for `fares`. CPU on `fares` stays low, so adding pods would not help. Confirm with `kubectl describe deploy fares -n railshack`.
</details>

### Lab 4 · "Customers say their coupon does not work" — `start 4`
Bookings succeed. The booking error rate is zero. Is anything wrong?

<details><summary>Answer</summary>

`offers` fails half its requests. `booking` ignores that error and charges the full price, so the customer loses the discount and the booking still returns 201. Filter traces with `{ resource.service.name="offers" && status=error }`. Lesson: a healthy success rate does not prove the business result is right.
</details>

### Lab 5 · "Booking takes 3 seconds longer, but everything is green" — `start 5`
Notifications are meant to be fire-and-forget. Are they?

<details><summary>Answer</summary>

`notifications` takes 4 seconds. `booking` calls it with `Fire`, which ignores the **error** but still **waits**, until the 3-second call timeout. The customer waits for an SMS. The extra time is exactly the timeout, which is always a clue. A real fix is a queue or a background call. Find `Fire` in `libs/gokit/kit.go`.
</details>

## Level 3: Kubernetes

### Lab 6 · A bad release — `start 6`
Run `kubectl get pods -n railshack` and `kubectl describe pod` on the bad one. Are users affected? Why not?

<details><summary>Answer</summary>

The image tag does not exist: `ImagePullBackOff`. The rollout uses `maxUnavailable: 0`, so the old pod keeps serving until a new one is ready. `kubectl rollout status` hangs, which is how a pipeline notices.
</details>

### Lab 7 · A pod that keeps dying — `start 7`
The app logs show nothing useful. Why? Where is the evidence?

<details><summary>Answer</summary>

The memory limit of `feedback` is 24 MiB, too little for Node.js. The kernel kills the process instantly (`OOMKilled`, exit code 137), so it cannot log anything. Look at *Last State* in `kubectl describe pod`, or `kubectl logs --previous`. Raising a limit is right only if the memory need is normal; if usage grows forever, it is a leak.
</details>

### Lab 8 · "Bookings fail, but PNR lookup works" — `start 8`
Use the *Data layer* dashboard, then look inside the database:

```bash
kubectl exec -n railshack postgres-0 -c postgres -- psql -U railshack -d railshack -c \
  "SELECT pid, application_name, state, wait_event_type, now()-query_start AS running, left(query,60) AS query FROM pg_stat_activity WHERE datname='railshack' ORDER BY running DESC NULLS LAST"
```

<details><summary>Answer</summary>

One session holds an exclusive lock on the `bookings` table, so every write waits (`wait_event_type = Lock`). Database CPU is low: it is **waiting**, not working. Recent PNRs still load because they come from Redis. Connections climb, because every timed-out request leaves one waiting behind. Find the blocker with `pg_blocking_pids(pid)`. The lock ends by itself after 10 minutes.
</details>

### Lab 9 · The cache is gone — `start 9`
Look up a PNR you booked earlier. Is it lost? What changed in the latency and in the database?

<details><summary>Answer</summary>

Redis has no pods. Nothing is lost, because PostgreSQL is the source of truth, but every lookup now reaches the database. With little data you may barely see it. At scale, losing a cache can overload the database, so capacity plans must include that case.
</details>

## Level 4: performance engineer

### Lab 10 · Your own JMeter test
Build this plan yourself, on your PC, against your own app's URL:
1. Thread Group: 10 users, 60 s ramp-up, 10 minutes. Header Manager: `Content-Type: application/json`.
2. `POST /api/auth/signup` with a unique user from a CSV file, then `POST /api/auth/login`. Extract `$.token`.
3. `GET /api/search/trains?from=NDLS&to=BSB&date=<tomorrow>`, with a Response Assertion and a think-time timer.
4. `POST /api/booking/book` with `Authorization: Bearer ${token}`, for 15% of users (Throughput Controller). Expect **201**.
5. Run it without the GUI: `jmeter -n -t plan.jmx -l results.jtl -e -o report`

Then repeat with 20 and 40 users. Plot users against throughput and P95. Where does throughput stop growing while P95 keeps rising? Name the resource that ran out, with evidence. Compare JMeter's P95 with Grafana's: why do they differ?

### Lab 11 · Look inside a JVM
While traffic is running, ask a Java service for a thread dump. This does not stop it:

```bash
kubectl exec -n railshack deploy/fares -- sh -c 'kill -3 1'
kubectl logs -n railshack deploy/fares --tail=400 | less
```

How many worker threads are there, and what are they doing? Are any `BLOCKED`? Repeat during Lab 3: what are the threads waiting in?

<details><summary>Answer</summary>

The service has a fixed pool of 32 workers. During Lab 3 the busy ones are `TIMED_WAITING` in `Thread.sleep`. At 800 ms each, one pod can serve at most 32 / 0.8 = **40 requests per second**, however low its CPU is. That is thread pool saturation.
</details>

### Lab 12 · Mystery incident
`bash labs/lab.sh mystery` breaks one random thing from labs 3 to 9. You have 30 minutes. Write the RCA, then run `reveal`:

> **Impact** (who, what, how long) · **Timeline** (UTC) · **Root cause** · **Evidence** (query, trace ID, log line) · **Why we did not notice sooner** · **Fix** · **Prevention**

You are ready for real incidents when you solve three mysteries in a row in under 15 minutes each.

## What this setup does not teach

Be honest about these in an interview, and learn them separately: Kafka or RabbitMQ (consumer lag), Dynatrace, continuous profiling, Linux host tuning, large databases (execution plans on millions of rows), and load from many generators. Good additions here: Pyroscope, database spans in the traces, and a Kafka queue that fixes Lab 5.
