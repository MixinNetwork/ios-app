# Notification Service Extension

## How iOS runs the extension
Apple doesn't document this as far as we could find. The table comes from the code and reports of other apps.

| Case | Does it happen? | Evidence |
| :--- | :--- | :--- |
| Several instances in one process, overlapping | Yes, design for it | Signal: iOS may handle notifications in parallel in one process, always on different threads. |
| Same instance used for another push | Possible | Signal: a push may or may not get the same instance as a previous one. |
| Process reused for later pushes | Yes | Signal: a push doesn't always start a new process. |
| Several processes at once | Not seen, not ruled out | A OneSignal developer has never seen two at once. |
Other limits:
* Each push has about 30 seconds.
* The process has a memory limit, reported as 24 MB memory. Overlapping pushes probably share it.
* iOS can suspend the process once no push is being handled. The databases and the process lock must be released before that, or iOS kills it with `0xDEAD10CC`.

## Problems solved by this design

1. **Overlapping pushes show raw content.** Each `didReceive` previously created its own `NotificationExtensionClient`, so the second push found the process lock busy and degraded with `.lockBusy`.
2. **A reused instance loses track of its first push.** `NotificationService` previously stored only one `Task?`. A second push on the same instance overwrote it, leaving the first push untracked if `serviceExtensionTimeWillExpire()` fired.
3. **A timeout interrupts everything.** `cancelForExpiration()` previously revoked the lease and posted the GRDB suspend notification process-wide, which would break all other pushes sharing the session.
4. **Flood amplification.** Broadcasting staging and catch-up wakeups to every waiting push caused $O(N \times M)$ SQLite queries during bursts, and flushing HTTP ACKs per push could block early notifications behind later messages or slow HTTP retries.

## Design

### 1. One shared client and reference-counted session per process

* `NotificationService` caches a single process-wide `NotificationExtensionClient` lazily (not as a singleton inside `Packages/MixinService`). If initialization fails before first unlock (`.protectedDataUnavailable`), the failure is not cached so later pushes retry after unlock.
* `NotificationExtensionClient` coordinates all overlapping pushes in the process through one shared `SignedInRuntime` (one `ProcessRuntimeLock`, one `ExclusiveLease`, one `StorageCluster`, one `WebSocketClient`, and one `MessagingEngine`).
* Session lifecycle states:
  * `idle`: no lock or databases held.
  * `opening`: one shared open task acquires the lock, validates credentials/clock/version, and opens storage. Additional pushes arriving while opening join the same open task instead of calling `tryAcquire` again.
  * `active`: all overlapping pushes run on the same `NotificationSession` and are tracked by `operationID`.
  * `tearingDown`: entered synchronously when the last active push finishes. The last push waits for teardown and lock release before returning. New pushes arriving during teardown wait for it to finish and then open a fresh session. If the Main App asked for the lock before it was released, they degrade instead, so the Main App can take it. After clock skew or a required update, the fresh session degrades while opening because both are saved.
* Cross-process contention (Main App, Share Extension, or a rare second NSE process) still uses non-blocking `tryAcquire(owner: .notificationService)` and degrades immediately with `.lockBusy`.

### 2. Per-instance push tracking

* Each `NotificationService` instance stores all of its in-flight pushes in an `OSAllocatedUnfairLock<[UUID: Task<Void, Never>]>` keyed by `operationID`, removing each entry when its task completes.
* `serviceExtensionTimeWillExpire()` drains and cancels every push tracked by that instance. Because each instance has its own map, other instances in the same process are unaffected, while an instance reused for overlapping pushes cannot leak its earlier push.
* Every push calls `contentHandler` from its own task and only after `NotificationExtensionClient` returns, guaranteeing that the last push never delivers before the process lock and SQLite pools are closed.

### 3. Scoped timeouts vs. last-push emergency interruption

* **Per-push soft deadline (`24s`)**: Each push runs with its own deadline inside `MessagingEngine.processNotificationMessage`. Hitting the deadline cancels only that push and never revokes the shared lease or interrupts SQLite.
* **Per-push hard expiration (`serviceExtensionTimeWillExpire`)**: `cancelForExpiration(operationID:)` inspects the shared synchronous control state without hopping to an actor:
  * If other non-expired pushes remain active on the session, it cancels **only** the expiring push's task and leaves the lease and SQLite untouched. The expiring push exits promptly and delivers raw content.
  * If no non-expired pushes remain (the expiring push is the last active push, or the session is already tearing down), it marks the session timed out and synchronously calls `SuspensionGate.interrupt()` (revoking the lease and posting `StorageCluster.postSuspendNotification()`), aborting blocked SQLite work so teardown finishes and releases the process lock before iOS suspends or kills the process (`0xDEAD10CC`).
* **Session-wide interruptions**: Main App preemption (`.mainAppDidRequestLock`, `.mainAppDidRequestExclusiveStorage`), `.requiresUpdate`, and `.clockSkewed` interrupt the entire shared session, cancel all active pushes, skip optional ACK flushing, and release the lock immediately.

### 4. Handling message floods within memory and time limits

* **Flat memory footprint (~24 MB limit)**: Overlapping pushes share one `SignedInRuntime` (each GRDB pool capped at 2 readers and 512 KiB cache) and one `WebSocketClient`. Waiting pushes keep only a lightweight task and continuation until their message is ready, then deliver and release `UNNotificationRequest` immediately.
* **Ordered single-consumer drain**: `ReceivePipeline` runs one staging consumer that drains `StagingStore` strictly in `created_at ASC` order up to the latest active catch-up target's `created_at`, shrinking automatically if that target cancels.
* **Per-message wakeups ($O(N + M)$ instead of $O(N \times M)$)**: `ReceivePipeline` indexes staging and catch-up waiters by `messageID` with watcher guards registered before SQLite checks, eliminating both lost wakeups and thundering-herd queries across concurrent pushes.
* **Background batched ACKs with teardown flush**: While the session is active, `AckDispatcher` batches and sends HTTP ACKs asynchronously as messages commit, so early pushes in a burst deliver as soon as their message is saved. A short bounded ACK flush (`min(teardownTimeout, 2s)`) runs once during graceful teardown of the last push and is skipped on preemption or expiration.
