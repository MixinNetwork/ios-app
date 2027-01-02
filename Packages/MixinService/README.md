# `MixinService` Architecture & Integration Guide

`Packages/MixinService` provides Mixin's core iOS client services across modular Swift 6.3+ targets. This document is the single source of truth for the package's invariants, module boundaries, Extension integrations, and the Main App `MixinClient` lifecycle architecture.

---

## 1. Platform & Compatibility Invariants

* **Platform**: iOS only (`arm64`), Swift 6.3+.
* **On-disk compatibility**: Preserve all existing App Group directory layouts, SQLite schemas and pending jobs, Keychain items, and `UserDefaults` keys so upgraded installations seamlessly resume existing data and pending work.
* **Wire compatibility**: Preserve Mixin client–server contracts, including HTTP and Blaze WebSocket payloads, message and receipt semantics, and Signal wire formats.
* **Swift API evolution**: Package Swift interfaces may evolve freely during host migration to simplify ownership, eliminate invalid states, and improve readability. Mixed-framework operation (`MixinServices` + `MixinService` simultaneously) and app downgrades are unsupported.

---

## 2. Module Responsibilities

See [Package.swift](Package.swift) for the target dependency graph.

| Module | Responsibility |
| :--- | :--- |
| [MixinFoundation](Sources/MixinFoundation/) | Infrastructure shared by the Main App and extensions: App Group paths (`AppGroupContainer`), kernel process locks (`ProcessLock`, `ProcessRuntimeLock`), revocable in-process lease (`ExclusiveLease`), Darwin notifications, `AppGroupUserDefaults` / `AccountUserDefaults`, logging (`MixinLogger` / `FileLogSink`), managed task queues, and cryptographic primitives (Ed25519, AES, SHA-3). |
| [MixinAuth](Sources/MixinAuth/) | Login sessions and credentials. `Authenticator` restores persisted accounts, manages sign-in, account updates, and sign-out; `AppGroupKeychain` manages lease-guarded session Keychain items; `DeviceIdentifierStore` manages the write-once, lock-free `deviceID` Keychain item; `RequestSigner` signs HTTP/WS JWTs with Ed25519. |
| [MixinStorage](Sources/MixinStorage/) | Account-scoped SQLite persistence via GRDB. `StorageCluster` opens and closes `UserStore` (conversations, messages, jobs), `SignalStore` (Signal protocol state), and `StagingStore` (inbound Blaze staging). Owns migrations, SQL queries, and atomic transactions. |
| [MixinTransport](Sources/MixinTransport/) | HTTP (`HTTPClient`) and Blaze WebSocket (`WebSocketClient`) networking, host routing (`HostRouter`), retries, reconnection, RPC framing, and authentication event reporting (clock skew vs. 401 deauthorization). Contains only the endpoints that the package itself calls. Endpoints used by the app alone live in `HTTPClient` extensions under `Mixin/Service/API`, with their request and response models. |
| [MessagingCrypto](Sources/MessagingCrypto/) | Signal protocol (`SignalProtocolEngine` over libsignal), `EncryptedProtocol` message envelopes, and streaming attachment encryption/decryption. |
| [MessagingEngine](Sources/MessagingEngine/MessagingEngine.swift) | Message workflows combining auth, transport, crypto, and storage. Structured into a coordinating core (`MessagingEngine`) plus process-selectable runtime pipelines: `ReceivePipeline`, `SendPipeline`, `ControlMessageSender`, `AttachmentTransferPipeline`, and `ExpiredMessageScheduler`. |
| [MixinClient](Sources/MixinClient/) | Umbrella host library (`@_exported import` of all lower modules). Assembles process locking, leases, auth, storage, transport, logging, and `MessagingEngine` into process-specialized entry points: `ProcessLockManager` + `OnboardingClient` + `MixinClient` (Main App), `NotificationExtensionClient` (NSE), and `ShareExtensionClient` (Share Extension). |
| [MixinReporting](Sources/MixinReporting/ErrorReporting.swift) | Process-wide handled-error reporting bridging to Bugsnag and Firebase Crashlytics without acquiring the App Group lock. |

---

## 3. Core Invariant: Single-Process Exclusive Access

**At any instant, at most ONE process (Main App, Notification Service Extension, or Share Extension) may access lock-guarded App Group shared state:**

* SQLite databases (`signal.db`, `mixin.db`, `task.db`, and any future App Group databases)
* App Group Keychain (`AppGroupKeychain`)

### Logging

Logging is independent of `ProcessRuntimeLock` and `ExclusiveLease`. All file sinks share one serial queue per process. Each entry captures its destination at submission. Keep the logger from the client that owns an operation, including across suspension and sign-out. Avoid looking up a new session from an asynchronous callback.

* Use `client.logs.tip.info(category: "TIP", message: "Checking counter")` or inject a `MixinLogger`. Extension sessions expose the same `logs` API. For development-only console output use `MixinLogger.debug(category:message:)`. Never log credentials, PINs, or mnemonic phrases.
* The Main App writes startup, onboarding and unfinished login checks to `Documents/login.log`. Restored accounts use the verification intent and PIN validation state. Call `client.finishLoginLogging()` after the login checks succeed. From then on, domains select files in `Documents/<identityNumber>/Log/`, except explicit `.login` entries which always use `Documents/login.log`.
* Notification and Share extensions write all domains to `notification.log` and `share.log` respectively in the account's log directory. On lock contention, read the existing `.serializedAccount` snapshot from App Group defaults solely to route the diagnostic to that same directory. Missing or invalid snapshots fall back to console only. The snapshot can be stale and cannot establish authentication. File entries include process, domain and category.
* File output starts at `info`. Each write opens and closes its file. At rotation, the last 1 MiB of a file over 2 MiB is retained. Flush waits for queued writes and does not invalidate the logger.

### User defaults

**`UserDefaults` (`cfprefsd` XPC, no `0xDEAD10CC` file lock) is intentionally outside `ExclusiveLease`**, with three lightweight boundaries:

* **No global singleton** (`AppGroupUserDefaults` is only exposed through `MixinClient.userDefaults` / `OnboardingClient.userDefaults` after Keychain confirms non-BFU, and through internal runtime objects).
* **Critical keys stay inside locked critical sections** (`Authenticator`, `StorageCluster`, `UserStore`, `MessagingEngine`, `reservePINIterator`, `signOut`, and extensions already execute under `ProcessRuntimeLock` + `ExclusiveLease`).
* **Client invalidation blocks stale writes** (signing out or finishing onboarding sets an atomic invalidation flag on the client's `UserDefaultsService` so old view controllers cannot overwrite the next account's shared keys).

* **Storage** — Declare each persisted key, its storage type, and its default value once in `MixinFoundation/UserDefaults/AppGroupUserDefaults+<Scope>.swift`. Declare preference change notification names on the same scope, e.g. `AppGroupUserDefaults.User.marketColorAppearanceDidChangeNotification`. Preserve existing key strings and notification names during migration.
* **App types** — For values stored as primitives, group typed properties by scope in the main App’s [UserDefaultsService+ScopeAccessor.swift](../../Mixin/Service/Foundation/UserDefaultsService+ScopeAccessor.swift). Add each property to the extension where `Scope == AppGroupUserDefaults.<Scope>`. Decode in the getter, including the fallback for unrecognized values. Encode in the `nonmutating set` and post any required notification after writing.
* **Call sites** — Use `client.userDefaults.user.marketColorAppearance` for a converted value and a typed subscript such as `client.userDefaults.wallet[.currencyCode]` for a value used as stored. Keep conversion and notification posting in the accessor. Use `modify` for read-modify-write operations that must be atomic within the client.

### Non-Negotiable Rules

1. **No global singletons inside `Packages/MixinService`**: Never add `static let shared` for `AppGroupUserDefaults`, `AppGroupKeychain`, any database store, or `MixinClient`.
2. **No direct SQLite / Keychain access outside a valid `ExclusiveLease`**: Never call `SecItem*` or open a GRDB `DatabasePool` without holding the process lock and an active lease.
   * **Narrow write-once exemptions**:
     * `deviceID` (`DeviceIdentifierStore`, Keychain tag `0x00`): device-level, write-once, immutable across sessions. Uses atomic `SecItemAdd` + `errSecDuplicateItem` re-read, explicit `AuthError.protectedDataUnavailable` reporting before first unlock (never caching a fallback), and in-process memory caching.
     * `firstLaunchDate` (`ProcessLockManager.LaunchMetadata`): resolved once per process under an active lease after Keychain confirms non-BFU (clearing stale session Keychain items before writing on fresh signed-out installs), then cached in memory as `nonisolated let firstLaunchDate: Date` on `MixinClient` / `OnboardingClient` and `ProcessLockManager.launchMetadata` for lock-free synchronous reads.
3. **No authenticated access on degraded paths**: The only account lookup allowed on lock contention is the read-only logging snapshot above. Do not open databases or access Keychain.
   * **Exception for sharing**: for the account in the snapshot, `PendingShareSession` may open `mixin.db` with `DatabaseMigrationPolicy.readOnly` under shared `storage-access.lock` and a short-lived lease. It never accesses Keychain, `signal.db`, `task.db` or the network.
4. **Zero open SQLite connections or file locks when suspended**: Prevent iOS `0xDEAD10CC` termination at all costs.

### Three-Layer Locking & Database Architecture

```text
ProcessRuntimeLock (strict lock order: storage-access.lock -> runtime-owner.lock)
  ├─ storage-access.lock (ProcessLock: O_SHLOCK / O_EXLOCK)
  │    ├─ .shared: normal active runtime & future concurrent WAL access to mixin.db
  │    └─ .exclusive: migrations, corruption recovery, sign-in/sign-out, DB deletion/reset
  └─ runtime-owner.lock (ProcessLock: O_EXLOCK)
       └─ single-process ownership of signal.db, task.db, WebSocket, MessagingEngine, Keychain writes
  └─> ExclusiveLease (revocable in-process capability token carrying storageMode: .shared | .exclusive)
        └─> NSFileCoordinator (.forMerging on per-DB `<db>.coord` URL, short-lived open + migrate only)
              └─> GRDB DatabasePool (BEGIN IMMEDIATE, SQLITE_FCNTL_PERSIST_WAL, lease-aware busy callback, suspension notifications)
```

1. **Layer 1 — Cross-Process Kernel Locks (`ProcessLock`, `ProcessRuntimeLock`)**:
   * Acquires advisory locks via `Darwin.open` (`O_CREAT | O_RDWR | O_CLOEXEC | O_NONBLOCK` + `O_SHLOCK` or `O_EXLOCK`). Each acquisition opens its own descriptor, so holders within one process conflict the same way as holders in different processes.
   * **Strict global lock order**: Always acquire `Documents/Locks/storage-access.lock` before `Documents/Locks/runtime-owner.lock`, and release in reverse order (`runtime-owner.lock` first, then `storage-access.lock`). Waiting acquirers hold zero kernel locks while sleeping.
   * **Exclusive storage upgrades**: While holding `runtime-owner.lock`, the Main App upgrades `storage-access.lock` from `.shared` to `.exclusive` for migrations (`upgradeDatabases`, `upgradeManagedDatabase`), destructive resets (`resetManagedDatabase`), and credential transitions (`commitSignIn`, `commitSignOut`), then downgrades back to `.shared` via `flock(fd, LOCK_SH | LOCK_NB)`.
   * **Never `unlink` lock files** (unlinking creates inode races). Releasing closes the file descriptor and posts the lock's Darwin notification. If a process crashes or is Jetsam-killed, the kernel releases descriptors automatically.
   * Cross-process signaling uses `DarwinNotificationCenter.shared`:
     * `.processLockReleased`: posted when `runtime-owner.lock` is released.
     * `.storageLockReleased`: posted when `storage-access.lock` is released or downgraded from `.exclusive` to `.shared`.
     * `.mainAppDidRequestLock`: posted by the Main App when contending on `runtime-owner.lock` so active extensions yield promptly.
     * `.mainAppDidRequestExclusiveStorage`: posted by the Main App when upgrading `storage-access.lock` to `.exclusive` so concurrent `.shared` holders yield promptly.
     * `.userDatabaseDidChange`: reserved cross-process notification for concurrent `mixin.db` writers.
2. **Layer 2 — Revocable In-Process Lease (`ExclusiveLease`)**:
   * Bound to `AppGroupKeychain` and `StorageCluster`, and tracks the active `storageMode` (`.shared` or `.exclusive`).
   * Calling `lease.revoke()` immediately blocks stray async reads/writes (`ExclusiveLeaseError.revoked`, `AuthError.sessionInactive`, `StorageError.sessionClosed`) and aborts in-flight SQLite busy retries within 25 ms.
3. **Layer 3 — GRDB Opening & `0xDEAD10CC` Defense (`DatabaseConfiguration`, `StorageCluster`)**:
   * Directory creation, `DatabasePool` opening, persistent WAL (`SQLITE_FCNTL_PERSIST_WAL = 1`), and migration checks run inside a short-lived `NSFileCoordinator.coordinate(writingItemAt:options: .forMerging, ...)` targeting a per-database coordination URL (`<db>.coord`) off the main thread. Targeting a distinct coordination URL avoids both SQLite POSIX advisory lock loss (never touching `.db` / `-wal` / `-shm` inodes) and coarse whole-directory locking (`Documents/` or `Documents/<identityNumber>/`).
   * **Concurrent WAL readiness**: GRDB 7 automatically uses `BEGIN IMMEDIATE` for write transactions; every pool uses a lease-aware `.callback` busy handler (25 ms retry cadence, aborting immediately on lease revocation) and caps extension connections with `PRAGMA cache_size = -512`.
   * **Strict lock order**: Acquire `ProcessRuntimeLock` before `NSFileCoordinator`; exit coordination as soon as `DatabasePool` is returned.
   * **Migration policy (`DatabaseMigrationPolicy`)**:
     * Every database open (`StorageCluster`, `SignalStore`, `UserStore`, `StagingStore`, `ManagedDatabase`) requires an explicit `DatabaseMigrationPolicy` (`.requireUpToDate` or `.migrate`).
     * Normal activation in `.mainApp` and all access in `.notificationService` / `.shareExtension` use `.requireUpToDate` (never create databases, run schema migrations, repair missing objects, or perform corruption recovery implicitly during `init`; return `.migrationRequiredInMainApp` if any upgrade or repair is pending).
     * `.migrate` and `ManagedDatabase.deleteFiles` are restricted strictly to `.mainApp` holding `lease.storageMode == .exclusive` (otherwise returning `.exclusiveStorageRequired`) and run only when the host explicitly invokes `MixinClient.upgradeDatabases()`, `MixinClient.upgradeManagedDatabase(_:)`, or `MixinClient.resetManagedDatabase(_:)`. Sign-out also deletes `signal.db`, and sign-in replaces it with an empty one.
   * **Fatal database errors**: When a query hits a missing table or corruption in any database except Signal, the process sets `needsRebuildDatabase`, flushes the log, and crashes so the next launch rebuilds the database. On `SQLITE_FULL` (disk full), it flushes the log and crashes without setting `needsRebuildDatabase`. A lost Signal table signs out instead, which deletes `signal.db`.
   * **`0xDEAD10CC` prevention**: Every pool sets `observesSuspensionNotifications = true`. On emergency suspension (`UIBackgroundTask` expiration or extension timeout), `SuspensionGate.interrupt()` synchronously revokes the lease and posts `StorageCluster.postSuspendNotification()` (`SQLITE_INTERRUPT`) without hopping to an actor.

---

## 4. Data Protection (Class C / Before First Unlock)

Mixin uses Class C protection (`NSFileProtectionCompleteUntilFirstUserAuthentication` for App Group files, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` for Keychain).

* **Never gate Class C access on `UIApplication.shared.isProtectedDataAvailable`**: That property reflects Class A (currently unlocked) and becomes `false` shortly after normal screen lock, which would break Notification Service Extension decryption while the screen is locked after first unlock.
* **Detect BFU from actual I/O & Keychain errors**:
  * `ProcessLock` maps `EPERM`, `EACCES`, and `NSFileWriteNoPermissionError` to `ProcessLockError.protectedDataUnavailable`.
  * `AppGroupKeychain` maps `errSecInteractionNotAllowed` to `AuthError.protectedDataUnavailable`.
  * `DatabaseConfiguration` maps `SQLITE_PERM`, `SQLITE_AUTH`, `EPERM`, `EACCES`, and Cocoa permission errors to `StorageError.protectedDataUnavailable`.
* **Never mistake BFU for `.signedOut`**: Before first unlock, `UserDefaults(suiteName:)` may silently return `nil` without throwing. `Authenticator` MUST always read Keychain (`sessionSecret`) before concluding `.signedOut`, guaranteeing BFU surfaces as `MixinClientError.protectedDataUnavailable`. Credentials that can be read but are corrupted do restore as `.signedOut`, and `openInitialClient()` reports the error.

---

## 5. Messaging Engine & Transport Rules

### Process Activation Matrix

| Process (`ProcessProfile`) | Active Runtime Modules | WebSocket & Protocol Rules |
| :--- | :--- | :--- |
| `.mainApp` | `ReceivePipeline` + `SendPipeline` + `ControlMessageSender` + `AttachmentTransferPipeline` + `ExpiredMessageScheduler` | Persistent WS (`Mixin-Blaze-1`), sends `LIST_PENDING_MESSAGES` + `RefreshOffset` on open, runs full signaling, uploads/downloads, and recovery. |
| `.notificationService` | `ReceivePipeline` + `ControlMessageSender` | Short-lived WS (`Mixin-Notification-Extension-1`), sends `LIST_PENDING_MESSAGES`, drains up to target `messageID`, best-effort HTTP ACK flush before teardown. |
| `.shareExtension` | `SendPipeline` + `ControlMessageSender` + `AttachmentTransferPipeline` | On-demand WS (`Mixin-Notification-Extension-1`), **must NOT send `LIST_PENDING_MESSAGES`**, **must ignore unsolicited inbound frames without ACKing**; direct-sends within deadline and leaves unfinished jobs in `UserStore`. |

### Protocol & Error-Handling Invariants

* **Mixin API error envelope**: Mixin API returns HTTP 2xx and encodes business errors in the JSON `error` field. Non-2xx HTTP status indicates transport/server unreachability—retain queued work for retry.
* **Fatal events**: `HTTPClient.fatalEvents()` and `WebSocketClient` distinguish:
  * `.requiresUpdate` stops the signed-in runtime and preserves credentials.
  * `.clockSkewDetected(serverTime:offset:)`: device clock is skewed; stop network access and present clock-skew UI without signing out.
  * `.unauthorized` / `.handshakeFailed(.invalidAuthorization)`: session revoked by server (401); trigger forced sign-out. The server only sends 401 to HTTP requests and WebSocket handshakes, never in a Blaze message.
* **WebSocket lifecycle**: `WebSocketClient.start()` and `stop()` control the connection. `waitUntilConnected()` only waits, so a cancelled or timed out caller never closes a connection that others use. `MixinClient` stops the connection when no messaging demand is left.
* **Outgoing rejection**: When the server permanently rejects an outgoing message, delete its job and keep the message status. `FAILED` is only for incoming messages that can't be decrypted.
* **HTTP-then-persist separation**: Never execute network I/O inside a `SignalStore` or `UserStore` transaction. Run HTTP first, verify task cancellation and client validity, then perform a short atomic SQLite write.
* **Signal lock ordering & 1v1 Sender Keys**: Both 1v1 and group `SIGNAL_*` messages use Sender Key (`encryptGroupMessage`); pairwise sessions are used only for `SIGNAL_KEY` distribution and `RESEND_MESSAGE` recovery. When combining Signal decryption with message persistence, always keep lock order `SignalStore -> UserStore`.
* **Lifecycle interruptions**: Treat `CancellationError`, `MixinClientError.lifecycleInterrupted`, `MixinClientError.clientInvalidated`, `AuthError.sessionInactive`, `StorageError.sessionClosed`, and `StorageError.databaseSuspended` as normal lifecycle interruptions—never mark messages `FAILED`, never drop `StagingStore` rows, and never cache cross-process shared state across a lock release/reacquisition cycle.
* **Failing staged messages**: Same as Android. `ReceivePipeline` never retries a message that can't be processed. It saves the message as `UNKNOWN`, acknowledges it as `DELIVERED` and moves on. If that can't be saved either, or the failure affects every message, like a full disk, it retries in place and keeps the order.

---

## 6. Main App Architecture: `ProcessLockManager`, `OnboardingClient`, and `MixinClient`

### Design Principles

1. **Decouple process locking from client/account state**: `ProcessLockManager` owns the kernel lock, `ExclusiveLease`, `UIBackgroundTask`, App lifecycle observation, and keep-alive demands. Clients never directly manipulate `ProcessRuntimeLock`.
2. **No global client; strict per-account client isolation**: View controllers receive their client via dependency injection (`init(client:)`). Signed-out flows use `OnboardingClient`; signed-in flows use an account-bound `MixinClient`. Switching accounts permanently invalidates the old `MixinClient` and creates a brand-new client instance, eliminating cross-account data leaks structurally.
3. **Two-layer mental model**:
   * **Public API (3 peer types for Main App)**:
     1. `ProcessLockManager` — process-wide lock & lifecycle coordinator.
     2. `OnboardingClient` — unauthenticated login/sign-up client; invalidates itself upon successful `signIn(...)` and returns a new `MixinClient`.
     3. `MixinClient` — single-account client held by view controllers across foreground/background cycles.
   * **Internal implementation (1 shared resource bundle)**:
     * `SignedInRuntime` (internal struct) — bundles the single-lease resources (`ExclusiveLease`, `AccountUserDefaults`, `AppGroupKeychain`, `Authenticator`, `StorageCluster`, `SignalProtocolEngine`, `HTTPClient`, `WebSocketClient`, `MessagingEngine`) that are created together on lock acquisition and torn down together on suspension. Shared by `MixinClient`, `NotificationExtensionClient`, and `ShareExtensionClient`.
     * `AuthenticatedSession`, `UnauthenticatedSession`, and a separate `LeaseScope` abstraction are eliminated from the Main App surface.
4. **One-line business ergonomics with transparent lock waiting**: View controllers call `try await client.users.fetch(id: id)` or `try await client.http.safeMe()` without knowing about locks, database open/close transitions, or account matching. When returning to the foreground while an extension briefly holds the lock, calls suspend asynchronously until the lock is acquired and then return normally instead of throwing errors.
5. **Explicit, UI-gated messaging startup**: `MessagingEngine` never auto-starts when `MixinClient` is constructed (especially on cold launch). A view controller (after passing `CheckSessionEnvironmentViewController` checks) explicitly calls `await client.startMessaging()`.
6. **Demand-driven keep-alive & graceful background drain**: Active calls keep the lock, database, and WebSocket alive in the background. A `UIBackgroundTask` begins synchronously in the `didEnterBackground` notification. Sign-in, sign-out, message composition, database upgrades and device transfers hold demands backed by their own `UIBackgroundTask`; `acquireKeepAlive(_:)` alone doesn't request background time. When leaving the foreground with no other demand active, `ProcessLockManager` holds a 10 s grace period (`backgroundGracePeriod`) to debounce quick switches and let short in-flight work finish, and drains pending outgoing messages and attachment uploads up to `backgroundDrainTimeout` (15 s) before cleanly shutting down and releasing the lock.

### Component Ownership Topology

```text
Host App (Mixin/)
  AppSessionHost (owned by AppDelegate — NOT a package singleton)
    ├─ Owns 1 ProcessLockManager (lives for the entire process lifetime)
    └─ Owns current active client: OnboardingClient | MixinClient
        └─ Injected into SceneDelegate -> RootVC -> Child VCs & CallService
           (Also bridges headless background wakes like Silent Push / PushKit
            into foreground Scene connections without creating duplicate clients)

Packages/MixinService / MixinClient
  ├─ ProcessLockManager (actor)
  │    ├─ Owns ProcessRuntimeLockHandle + ExclusiveLease + SuspensionGate
  │    ├─ Observes AppLifecycleDriver (UIApplication foreground/background/BFU + UIBackgroundTask)
  │    ├─ Tracks KeepAliveDemands (.foreground, .activeCall, .silentPush, .notificationReply, .voipPush, .messageComposition, .databaseUpgrade, .deviceTransfer)
  │    └─ Drives attached ProcessLockParticipant (1 active client at a time)
  │
  ├─ OnboardingClient (actor: ProcessLockParticipant)
  │    └─ Unauthenticated runtime -> signIn(...) rotates lease, invalidates self, returns MixinClient
  │
  └─ MixinClient (actor: ProcessLockParticipant)
       ├─ Bound to one account and session (userID, identityNumber, sessionID)
       ├─ Status: .suspended | .pendingUpgrade(PendingUpgradeRuntime) | .active(SignedInRuntime) | .invalidating | .invalidated
       ├─ Transparently awaits readiness on userStore / http
       ├─ Explicit manual database upgrades: needsDatabaseUpgrade / upgradeDatabases / needsManagedDatabaseUpgrade / upgradeManagedDatabase
       ├─ Synchronous, account-bound userDefaults service (lock-free NSUserDefaults + invalidation write guard)
       ├─ Remembers wantsMessagingRunning (default false; auto-resumes on foreground only if true)
       ├─ In-memory ManagedTaskQueue and network observation for the signed-in session
       ├─ Persistent cross-background events() & lifecycleEvents() streams
       └─ Client-owned MixinLoggers shared across runtime activations
```

---

### Core Interfaces

#### 1. `ProcessLockManager`

```swift
public enum ProcessKeepAliveReason: Hashable, Sendable {
    case foreground
    case activeCall(UUID)
    case silentPush(UUID)
    case notificationReply(UUID)
    case voipPush(UUID)
    case messageComposition(UUID)
    case databaseUpgrade(UUID)
    case deviceTransfer(UUID)
}

/// Idempotent RAII keep-alive token. Releasing drops the associated demand.
public final class ProcessKeepAliveToken: Sendable {
    public let reason: ProcessKeepAliveReason
    public func release()
    deinit // calls release()
}

/// Wraps UIApplication state, lifecycle notifications, and UIBackgroundTask for ProcessLockManager.
/// Main App only: extensions cannot use `UIApplication.shared`.
public final class AppLifecycleDriver: Sendable {

    /// Idempotent RAII background task handle. Ending it more than once is a no-op.
    public final class BackgroundTaskHandle: Sendable {
        /// `false` if the system didn't grant any background time, or the task has ended.
        public var isValid: Bool { get }
        public func end()
        deinit // calls end()
    }

    public var initialApplicationState: AppLifecycleState { get async }

    public init()

    /// `.didEnterBackground` carries a background task begun synchronously in the notification.
    public func lifecycleEvents(
        onBackgroundTimeExpired: @escaping @Sendable () -> Void,
    ) -> AsyncStream<AppLifecycleEvent>

    @MainActor
    public func beginBackgroundTask(
        name: String,
        expirationHandler: @escaping @Sendable (BackgroundTaskHandle) -> Void,
    ) -> BackgroundTaskHandle
}

/// Internal bridge between ProcessLockManager and the single currently attached client.
protocol ProcessLockParticipant: AnyObject, Sendable {
    /// Called after the kernel lock is held and a fresh ExclusiveLease is minted.
    func activate(lease: ExclusiveLease, container: AppGroupContainer) async throws(MixinClientError)

    /// Called when all keep-alive demands drop to zero (e.g. background entry without active call).
    /// Allows bounded graceful draining (outgoing messages & attachment uploads) until `deadline`.
    /// Cancelled immediately if foreground returns or background budget nears expiration.
    func prepareForSuspension(deadline: ContinuousClock.Instant) async

    /// Mandatory teardown: stop WS & MessagingEngine, finish short in-flight DB ops,
    /// flush FileLogSink, revoke lease, and close StorageCluster.
    func deactivate(timeout: Duration) async

    /// Notifies the participant of lock state changes (e.g. backgrounded while waiting for lock,
    /// or BFU protectedDataUnavailable) so pending waiters can wake cleanly.
    func lockStateDidChange(_ state: ProcessLockManager.State) async
}

public actor ProcessLockManager {

    public enum State: Equatable, Sendable {
        case released
        case acquiring
        case held(leaseID: UUID)
        case draining        // Running bounded background drain; foreground return cancels drain -> .held
        case releasing       // Running mandatory teardown and releasing kernel lock
        case protectedDataUnavailable
        case failed(MixinClientError)
    }

    public enum InitialClient: Sendable {
        case onboarding(OnboardingClient)
        case signedIn(MixinClient)
    }

    public struct LaunchMetadata: Sendable, Equatable {
        public let firstLaunchDate: Date
        public let isFirstLaunch: Bool
    }

    public nonisolated var launchMetadata: LaunchMetadata? { get }
    public private(set) var state: State

    public init(
        configuration: MixinClientConfiguration,
        lifecycleDriver: AppLifecycleDriver,
        reporter: MixinErrorReporter,
    ) throws(MixinClientError)

    /// Synchronous, nonisolated registration of a keep-alive demand (safe inside PushKit callbacks).
    public nonisolated func acquireKeepAlive(
        _ reason: ProcessKeepAliveReason,
    ) -> ProcessKeepAliveToken

    /// Waits until the process lock is held (or throws on timeout / cancellation / BFU / failure).
    public func waitUntilHeld(timeout: Duration?) async throws(MixinClientError)

    /// Inspects persisted credentials under the active lease and creates the initial client
    /// (`OnboardingClient` or `MixinClient` with `MessagingEngine` stopped).
    public func openInitialClient() async throws(MixinClientError) -> InitialClient

    /// Suspends until any in-flight release finishes and the kernel lock is dropped
    /// (used by silent push before calling `fetchCompletionHandler`).
    public func waitUntilReleased() async

    /// Synchronous emergency circuit breaker for UIBackgroundTask expiration (`0xDEAD10CC` defense).
    public nonisolated func interruptForSuspension()

    /// Single-flight onboarding client creation after a `MixinClient` has signed out and invalidated.
    public func openOnboardingClient() async throws(MixinClientError) -> OnboardingClient

    /// Internal: replaces `signal.db`, persists credentials, rotates the ExclusiveLease,
    /// invalidates the outgoing `OnboardingClient`, and returns a brand-new `MixinClient`
    /// without dropping the kernel `ProcessRuntimeLockHandle`.
    func commitSignIn(
        from onboardingClient: OnboardingClient,
        account: Account,
        sessionPrivateKey: Ed25519PrivateKey,
        pinToken: Data?,
    ) async throws(MixinClientError) -> MixinClient

    /// Internal: executes sign-out under exclusive storage access, clears the outgoing
    /// `MixinClient` participant, and rotates to a standby lease without dropping the
    /// kernel `ProcessRuntimeLockHandle`.
    func commitSignOut(
        from client: MixinClient,
        reason: MixinClient.SignOutReason,
    ) async throws(MixinClientError)
}
```

#### 2. `OnboardingClient`

```swift
public actor OnboardingClient: ProcessLockParticipant {

    public nonisolated let deviceID: String
    public nonisolated let firstLaunchDate: Date
    public nonisolated let userDefaults: OnboardingUserDefaultsService

    public var http: HTTPClient { get async throws }

    public func initializeSignalIdentity() async throws -> UInt32
    public func mnemonicsEntropy() async throws -> Data?
    public func setMnemonicsEntropy(_ entropy: Data?) async throws
    public nonisolated let logs: MixinLoggers

    /// Persists credentials, flushes `login.log`, rotates the ExclusiveLease via
    /// `ProcessLockManager.commitSignIn`, permanently invalidates this OnboardingClient,
    /// and returns a brand-new account-bound MixinClient (with MessagingEngine stopped).
    public func signIn(
        account: Account,
        sessionPrivateKey: Ed25519PrivateKey,
        pinToken: Data?,
    ) async throws(MixinClientError) -> MixinClient
}
```

#### 3. `MixinClient`

```swift
public actor MixinClient: ProcessLockParticipant {

    public enum LifecycleEvent: Sendable, Equatable {
        /// Lock was re-acquired and SQLite reopened after suspension; visible VCs should refresh.
        case didResumeAccess
        /// Network access is stopped until `resumeFromClockSkew()` succeeds. Present ClockSkewViewController without signing out.
        case clockSkewDetected
        /// Terminal state: this client is permanently dead; host must route to OnboardingClient.
        case invalidated(SignOutReason)
    }

    public enum SignOutReason: Sendable, Equatable {
        case userInitiated
        case sessionRevoked(path: String?, requestID: String?)
    }

    public nonisolated let userID: String
    public nonisolated let identityNumber: String
    public nonisolated let sessionID: String
    public nonisolated let deviceID: String
    public nonisolated let firstLaunchDate: Date
    public nonisolated let attachments: AttachmentStorageLocation
    public nonisolated var attachmentTransfers: AttachmentTransferService { get }
    public nonisolated let userDefaults: UserDefaultsService
    public private(set) var account: Account

    // MARK: - One-line resource access (transparently awaits foreground lock acquisition)

    public func userStore<T>(
        _ operation: @Sendable (UserStore) async throws -> sending T,
    ) async throws -> sending T

    public var http: HTTPClient { get async throws }

    public func secrets<T: Sendable>(
        _ operation: @Sendable (SecretStore) throws -> T,
    ) async throws -> T

    public func encryptWithPINToken(_ plaintext: Data) async throws -> Data
    public func decryptWithPINToken(_ ciphertext: Data) async throws -> Data
    public func signTIPSecret(
        pin: Data,
        message: Data,
    ) async throws -> (publicKey: Data, signature: Data)
    public func sessionKeyAgreement(
        with peerX25519PublicKey: Data,
    ) async throws -> Data
    public func reservePINIterator() async throws -> UInt64

    // MARK: - Explicit database upgrades

    /// Reports whether core storage (`signal.db`, `mixin.db`, `task.db`) or account upgrade metadata requires migration.
    public func needsDatabaseUpgrade() async throws(MixinClientError) -> Bool

    /// Explicitly creates, migrates, repairs, or recovers core storage, persists the signed-in account user,
    /// and transitions the client from `.pendingUpgrade` to `.active`. The host commits the version separately.
    public func upgradeDatabases() async throws(MixinClientError)

    /// Reports whether a host-owned managed database (e.g. `web3.db`, `perps.db`) requires creation, migration, repair, or recovery.
    public func needsManagedDatabaseUpgrade(
        _ descriptor: ManagedDatabaseDescriptor,
    ) async throws(MixinClientError) -> Bool

    /// Explicitly creates, migrates, repairs, or recovers a host-owned managed database under the active lease.
    public func upgradeManagedDatabase(
        _ descriptor: ManagedDatabaseDescriptor,
    ) async throws(MixinClientError)

    /// Stable across suspension and reactivation.
    public nonisolated func finishLoginLogging()
    public nonisolated let logs: MixinLoggers
    public nonisolated let managedTaskQueue: ManagedTaskQueue

    /// Uploads initial Signal keys over HTTP and restores mobile sessions before messaging starts.
    public func prepareSignalForLogin() async throws

    // MARK: - Explicit MessagingEngine control

    /// Marks `wantsMessagingRunning = true` and starts MessagingEngine + WebSocket.
    /// Automatically resumes on subsequent foreground lock reacquisitions until sign-out.
    public func startMessaging() async

    /// Headless bounded sync for silent push: starts MessagingEngine, connects WS,
    /// waits for LIST_PENDING_MESSAGES + ReceivePipeline drain + ACK flush within `timeout`,
    /// without altering the foreground `wantsMessagingRunning` flag.
    public func syncPendingMessages(timeout: Duration) async throws

    /// Headless bounded send for notification replies: makes sure MessagingEngine and WS are running,
    /// and waits until the enqueued message leaves `.sending` or `timeout` elapses,
    /// without altering the foreground `wantsMessagingRunning` flag.
    public func sendEnqueuedMessage(id: String, timeout: Duration) async -> MessageStatus?

    public func enqueueMessage(_ request: OutgoingMessageRequest) async throws -> Message
    public func withMessaging<T: Sendable>(
        _ operation: @Sendable (MessagingEngine) async throws -> T,
    ) async throws -> T

    // MARK: - Persistent client-lifetime streams (survive background/foreground; finish on invalidation)

    public func events() -> AsyncStream<MessagingEvent>
    public func lifecycleEvents() -> AsyncStream<LifecycleEvent>
    public func accountUpdates() -> AsyncStream<Account>

    // MARK: - Account updates & single-flight sign-out

    public func updateAccount(_ account: Account) async throws(MixinClientError) -> Account
    public func refreshAccount() async throws(MixinClientError) -> Account
    public func signOut(reason: SignOutReason) async throws(MixinClientError)
}
```

### Attachment transfers

Use `client.attachments` to resolve local paths and `client.attachmentTransfers` to manage transfers. Each messaging runtime owns one transfer pipeline. An `AttachmentID` includes the parent transcript ID so a forwarded attachment can have the same message ID as the original.

* Chat, Gallery and SharedMedia keep the token returned by `observe(_:automatic:onChange:)` while the item is visible. The observation follows runtime changes. Releasing the token removes only that view's demand. With `automatic: false`, the view only observes progress.
* Use `resume(_:)` for the user's retry action and `cancel(_:)` for explicit cancellation across all views. Manual downloads and playback prefetch started with `startDownload(_:priority:)` outlive the view.
* Use `download(_:priority:)` to await a local URL. Cancelling the calling task releases one waiter. The pipeline can stop the download when no waiters or retained requests remain.
* `state(for:)` and `states(for:)` expose transfer state in the current runtime. Suspension ends the stream. Persisted media status events still carry the message's updated filename.

### Database access

* Use the injected client directly for single operations, e.g. `try await client.users.save(user)` or `try await client.messages.fetchItem(id: id)`. For API responses, `try await client.users.upsertProfiles([response])` also updates the related app records and preserves deactivation state.
* `MixinClient` and `UserStore` share the table methods on `UserDatabaseExecutor`. A table obtained from the client resolves the active store on every call. A table obtained from a concrete store is bound to that store's lease and throws `StorageError` after it closes. Synchronous queries are available only on a concrete store.
* Keep SQL in the corresponding table file in `MixinStorage`. When a query also runs inside a shared snapshot, define it on `UserStore.Chat` in that file. Extend the table in `MixinClient` to bind client-only types such as `MessageItem` or to convert transcript content.
* Use `readChat` for several projections that need one consistent snapshot. Use one `write` transaction for changes that must commit together. Separate calls have separate transactions, even within a `userStore` closure. Keep network calls outside database transactions.
* Web3 and perpetuals use `ManagedDatabaseExecutor` with their own descriptors. The client waits for pending upgrades before opening the database. Signal tables remain scoped to `SignalDatabaseExecutor` and retain the synchronous Signal transaction context.

### Resource-aware managed tasks

* The main app shares one in-memory queue across runtime activations for the same signed-in session. Sign-out stops it. Extensions own separate queues for their limited runtime lifetimes. No task state is persisted.
* Submit main app tasks through `session.managedTasks.submit(task)` or await a result with `try await session.managedTasks.run(task)`. Each attempt receives the same `SignedInSession` in `run(in:)` and accesses its dependencies through `session.client`, `session.tip`, or another session service. The client manages resource availability and shutdown of the underlying `managedTaskQueue`.
* The queue holds a reference-type context weakly between attempts. Keep it alive through its owner and avoid capturing it in the task, retry policy, or waiting closure. If the context has been released when the queue next checks the task, it cancels the entry and resumes waiters with `CancellationError` regardless of retry policy. Use the context-free overloads for `Void`.
* A `ManagedTask` specifies its `requirements` using `.network`, `.database`, and `.keychain`. Network availability comes from `NetworkPathMonitor`. A pending upgrade permits keychain access only. A ready runtime permits both database and keychain access. Entering the background with an active keep-alive leaves available resources intact.
* The queue coalesces callers by key. Losing a required resource interrupts only the current attempt. The queue retains the task and its waiters, accepts a late success, and waits for the old attempt to exit before starting over. Waiting for resources consumes neither a concurrency slot nor a retry. Other failures use the task's retry policy and exponential backoff. A nil attempt limit allows unlimited retries.
* Tasks must be safe to restart. Resolve lease-bound services on every attempt from a stable context. Use stable request identifiers or check the server's state before repeating writes. A caller cancelling its wait leaves shared work in the queue. Use `cancel(key:)` to discard the logical task.
* The home container awaits `CheckTIPCounterTask` and presents any required recovery UI. The existing MessagingEngine closures capture runtime resources and remain scoped to their synchronizer. Its teardown cancels those keys before storage closes.

### Waiter & In-Flight Operation Semantics inside `MixinClient`

* **When `status` is `.active(runtime)`**:
  * `userStore { ... }` increments `inFlightStorageOps`, executes `operation(runtime.storage.userStore)`, and decrements on exit. During graceful `deactivate`, `MixinClient` awaits `inFlightStorageOps == 0` (bounded by `teardownTimeout`) before revoking the lease and closing GRDB, preventing spurious `StorageError.sessionClosed` errors on normal background transitions.
  * Read `client.http` at each call site to get the current transport. A retained `HTTPClient` rejects new requests after lease revocation. HTTP calls run outside `inFlightStorageOps` so slow requests never block SQLite teardown.
* **When `status` is `.suspended`**:
  * Callers suspend on a cancellable `readyWaiters` continuation until the process re-acquires the lock and reactivates, even while `ProcessLockManager` is `.released`.
  * If the caller's `Task` is cancelled (e.g., user pops the view controller), `withTaskCancellationHandler` removes the continuation immediately and resumes it with `CancellationError`.
  * `.protectedDataUnavailable` and `.failed(error)` still resume pending waiters immediately with that error.
* **When `status` is `.invalidating` or `.invalidated`**:
  * Every call and pending waiter immediately throws `MixinClientError.clientInvalidated`.

---

## 7. Detailed Lifecycle Scenarios

### Required app updates

A signed Mixin HTTP request or Blaze message with status `202` and code `10006` emits a `.requiresUpdate` fatal event. The signed-in client in each process uses `UnlockedResources` to write `Bundle.main.fullVersion` to `global[.requiresUpdateVersion]` before stopping its session. A revoked lease cannot write the flag. The notification extension can finish before consuming the event. In that case, a later signed-in request can trigger the update again.

Unsigned login requests still return the original error to the login screen. Bot services such as Route have independent version policies and leave the response to the calling screen.

Each process checks the stored version after restoring a signed-in session and before opening storage or starting network clients. The main app observes `ProcessLockManager.State.failed(.requiresUpdate)`, invalidates the runtime without signing out, releases the lock and presents the update screen. Foreground transitions and keep-alive demands cannot restart that version. The notification extension delivers the original content and the share extension closes its session. No update-specific Darwin notification or polling is needed. A different version or build can start normally.

### Clock skew

Clock skew stops the network like a required update, but the main app keeps its client, lease and storage because the user can fix the clock. `HTTPClient` only reports the skew and throws `.cancelled`, so retry loops exit. `MixinClient` writes `global[.isClockSkewed]`, makes `http` throw `.lifecycleInterrupted`, suspends `managedTaskQueue`, disconnects the WebSocket, stops `MessagingEngine` and emits `LifecycleEvent.clockSkewDetected`. Foreground transitions, relaunches and messaging demands cannot restart them while the flag is set.

`ClockSkewViewController` calls `MixinClient.resumeFromClockSkew()`. It sends the only request allowed in this state, `HTTPClient.accountVerifyingClock()`, then clears the flag and restarts everything.

The extensions write the same flag and stop on clock skew. They don't start network clients while it is set, and only the main app clears it. Bot services such as Route are not affected.

### Scenario 1: Cold Launch (Foreground)

1. `AppDelegate` initializes `ErrorReporting.start(process: .mainApp)` and constructs `AppSessionHost` (which creates `ProcessLockManager` hooked to `UIApplication`).
2. `SceneDelegate` displays a neutral launch/placeholder screen matching `LaunchScreen.storyboard`—no App Group files, Keychain, or `UserDefaults` are touched yet.
3. `ProcessLockManager` automatically holds `.foreground` demand and attempts `ProcessRuntimeLock.tryAcquire()`.
   * If an extension holds the lock, `ProcessLockManager` publishes `.acquiring`, posts `.mainAppDidRequestLock`, and waits/retries until the extension yields.
4. Once `.held`, `AppSessionHost` calls `try await lockManager.openInitialClient()`:
   * **Signed out**: returns `.onboarding(onboardingClient)` -> `SceneDelegate` installs `LoginNavigationController(client: onboardingClient)`.
   * **Signed in**: returns `.signedIn(mixinClient)` (`wantsMessagingRunning == false`) -> `SceneDelegate` installs `CheckSessionEnvironmentViewController(client: mixinClient)`. If core storage requires creation, schema migration, repair, or corruption recovery, `MixinClient` activates into `.pendingUpgrade` (HTTP, Keychain, account updates, logging, and sign-out remain available; SQLite access throws `.migrationRequiredInMainApp`) instead of migrating during `init`.
5. `CheckSessionEnvironmentViewController` verifies clock skew, username, upgrades, chat restore, Signal loading, PIN, and Safe/Classic wallet.
   * `DatabaseUpgradeViewController.requirement(session:)` checks core storage, Web3, and Perps. If every outdated database is missing, e.g. after signing up on a fresh device, `CheckSessionEnvironmentViewController` creates them without leaving its loading view. `DatabaseUpgradeViewController` is displayed only when an outdated database exists. Both call `DatabaseUpgradeViewController.upgrade(session:sessionHost:)`, which upgrades all three in that order, holding `acquireDatabaseUpgradeKeepAlive()` until the version is saved.
   * Upgrades come before chat restoration, because records from another phone are saved into the opened databases. iCloud restoration calls `replaceUserDatabase(withBackupAt:)`, which closes the storage, removes `mixin.db` with its WAL, moves the backup in and sets `needsRebuildDatabase`. The upgrade then runs again.
   * After the database upgrades and any legacy cache cleanup, `upgrade(session:sessionHost:)` checks that the same session and process lock lease are still current. It then applies version-specific preferences, clears `needsRebuildDatabase`, and writes `localVersion` last. Failed database upgrades leave the previous version available for retry.
   * `SignalLoadingViewController` calls `client.prepareSignalForLogin()` before syncing circles. Login and WebSocket PreKey replenishment share key generation and storage. Login uses the active runtime’s HTTP client and checks its lease before marking each step complete.
6. Only when all environment checks pass does the host transition to `HomeContainerViewController(client:)` and call `await client.startMessaging()`.

### Scenario 2: Foreground → Background (Normal, No Active Call)

1. `UIApplication.didEnterBackgroundNotification` fires -> `AppLifecycleDriver` synchronously begins a `UIBackgroundTask`, held until the lock is released or demanded again -> `ProcessLockManager` drops `.foreground` demand.
2. `ProcessLockManager` inspects remaining demands:
   * If any demand remains (e.g. `.activeCall` or `.silentPush`), **do nothing**—keep WS, DB, and process lock open.
   * If demands are now empty:
     1. Immediately begin a `UIBackgroundTask` whose `expirationHandler` synchronously calls `lockManager.interruptForSuspension()` unless a demand has returned.
     2. Enter `.draining` and call `await participant.prepareForSuspension(deadline: now + 15s)` (leaving ~5–10s safety margin before iOS's ~25–30s background task limit).
     3. Inside `MixinClient.prepareForSuspension(deadline:)`:
        * Checks whether `MessagingEngine` is running AND whether `SendPipeline` has pending/in-flight outgoing messages **or** `AttachmentTransferPipeline` has pending/active uploads.
        * If **no** outgoing messages or uploads are active, returns immediately (`0ms`) so the lock is released promptly.
        * If work is in flight, awaits `messaging.drainOutgoingForBackground(until: deadline)` until both queues drain cleanly or `deadline` expires (unfinished large uploads remain persisted in `UserStore` jobs and automatically resume on the next foreground activation).
     4. **Foreground bounce protection**: If `UIApplication.willEnterForegroundNotification` arrives while in `.draining`, `ProcessLockManager` cancels the drain task, restores `.foreground`, ends the `UIBackgroundTask`, and transitions directly back to `.held`—DB and WS never even close.
     5. Once draining finishes (or deadline hits), enter `.releasing` and call `await participant.deactivate(timeout: 5s)`:
        * Mark the database and keychain unavailable to the session queue, disconnect `WebSocketClient`, and tear down `MessagingEngine`.
        * Wait briefly for short `inFlightStorageOps` to finish.
        * Revoke `ExclusiveLease`, close `StorageCluster`, flush `FileLogSink`.
     6. Release `ProcessRuntimeLockHandle` (drops kernel `O_EXLOCK` and posts `.processLockReleased`), transition to `.released`, and end the `UIBackgroundTask`.
3. **Emergency `0xDEAD10CC` fallback**: If iOS invokes `expirationHandler` before step 6 finishes, `SuspensionGate.interrupt()` synchronously revokes the lease and posts `StorageCluster.postSuspendNotification()` (`SQLITE_INTERRUPT`), aborting blocked SQLite work so teardown finishes and releases the lock before suspension.

### Scenario 3: Background → Foreground (Same Account)

1. Existing view controllers (`HomeViewController`, `ConversationViewController`, etc.) remain on screen displaying their in-memory content—**never show a blank screen**.
2. `UIApplication.willEnterForegroundNotification` fires -> `ProcessLockManager` acquires `.foreground` demand.
3. If an extension currently holds the lock:
   * `ProcessLockManager` enters `.acquiring` and posts `.mainAppDidRequestLock`.
   * If the user taps a conversation or triggers a query (`try await client.conversations.fetch(id: id)`), `MixinClient` sees `.suspended` + `.acquiring` and **suspends the caller's `Task` without throwing** (main thread stays completely responsive for scrolling/typing).
   * If the user navigates away and cancels the `Task`, the waiter exits immediately with `CancellationError`.
4. As soon as the extension releases the lock, `ProcessLockManager` mints a new `ExclusiveLease` and calls `await client.activate(lease:container:)`:
   * `MixinClient` opens a fresh `SignedInRuntime` (reopening `StorageCluster`, `HTTPClient`, `WebSocketClient`, and `MessagingEngine`).
   * If `wantsMessagingRunning == true`, `MixinClient` automatically restarts `MessagingEngine` and reconnects WebSocket. If `wantsMessagingRunning == false` (e.g. user was still in `CheckSessionEnvironmentViewController`), `MessagingEngine` stays stopped.
   * All suspended `readyWaiters` resume immediately and execute against the newly opened `UserStore`/`HTTPClient`.
   * `MixinClient` emits `.didResumeAccess` on `lifecycleEvents()` so visible view controllers can refresh any rows modified by NSE or Share Extension while backgrounded.

### Scenario 4: Silent Push Wake (Background, Cold or Warm)

1. `AppDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:)` runs.
2. If `UIApplication.shared.applicationState == .active`, call `completionHandler(.noData)` immediately.
3. Otherwise, delegate to `AppSessionHost.handleSilentPush(completionHandler:)`:
   1. Acquire `let token = lockManager.acquireKeepAlive(.silentPush(UUID()))`.
   2. Await `try await lockManager.waitUntilHeld(timeout: .seconds(5))`. On timeout or `.protectedDataUnavailable`, release `token`, await release if needed, and call `completionHandler(.noData)`.
   3. Obtain the existing `MixinClient` (if warm) or call `lockManager.openInitialClient()` (if cold-launched in background). If `.onboarding`, release `token`, await release, and call `completionHandler(.noData)`.
   4. Evaluate the **shared host messaging-readiness predicate** (shared with `CheckSessionEnvironmentViewController`, requiring no VC): e.g. `!needsDatabaseUpgrade && !isClockSkewed && signalLoaded && loginPINValidated`. Because `MixinClient.activate` opens storage with `.requireUpToDate`, silent push never triggers migrations in the background. If not ready, release `token`, await release, and call `completionHandler(.noData)`.
   5. Run `try await client.syncPendingMessages(timeout: .seconds(20))` (starts `MessagingEngine`, connects WS, runs `LIST_PENDING_MESSAGES`, drains `ReceivePipeline` until idle or timeout, flushes HTTP ACKs, updates app badge count, stops `MessagingEngine` if foreground didn't take over).
   6. Call `token.release()` and **`await lockManager.waitUntilReleased()`** (unless another demand such as `.foreground` or `.activeCall` became active in the meantime).
   7. Invoke `completionHandler(.newData)` **only after** SQLite is closed and the kernel lock is released.

### Scenario 5: PushKit VoIP Wake & Active Call Across Background

iOS 13+ strictly requires calling `CXProvider.reportNewIncomingCall` **synchronously** inside `pushRegistry(_:didReceiveIncomingPushWith:for:completion:)`; awaiting an async process lock before reporting will cause iOS to terminate the app and revoke VoIP push delivery.

1. **Synchronous phase inside `didReceiveIncomingPushWith`**:
   * Parse call metadata directly from the PushKit payload (`user_id`, `message_id`, `conversation_id`, `name`, `full_name`).
   * **Synchronously** acquire `let callToken = lockManager.acquireKeepAlive(.activeCall(callUUID))` (and begin a short `UIBackgroundTask` bridging until CallKit audio activates).
   * **Synchronously** call `CXProvider.reportNewIncomingCall(with: callUUID, update: ...)` using the payload display name and invoke PushKit's `completion()`.
2. **Asynchronous validation & signaling phase**:
   * Await `AppSessionHost.ensureSignedInClient()` (acquires process lock, preempting NSE via `.mainAppDidRequestLock`, opens `MixinClient` if cold-launched).
   * If `.protectedDataUnavailable`, `.onboarding`, upgrade required, or `messageID` was already processed/cancelled in `UserStore`: end the CallKit call immediately (`reportCall(with:endedAt:reason:)`) and call `callToken.release()`.
   * Otherwise, enrich CallKit UI via `reportCall(with:updated:)` from `UserStore` and ensure `MessagingEngine` / WebSocket is running for WebRTC/Kraken call signaling (`CREATE_CALL`, `CREATE_KRAKEN`, `LIST_KRAKEN_PEERS`).
3. **Foreground → Background during active call**:
   * `ProcessLockManager` removes `.foreground`, sees `.activeCall(callUUID)` is still present, and **keeps WebSocket, SQLite, and the kernel lock active**.
4. **Call end**:
   * `CallService` calls `callToken.release()`.
   * If the app is in the foreground, `.foreground` keeps the lock active.
   * If the app is in the background and no other demand remains, `ProcessLockManager` immediately runs the standard `UIBackgroundTask` drain + teardown + lock release flow (ensuring final call-history messages and hangup signals flush cleanly before releasing the lock).
5. **Cold-launch PushKit → User opens app to foreground**:
   * When `SceneDelegate` connects later, it receives the exact same `MixinClient` already held by `AppSessionHost`—never creating a competing client.

### Scenario 6: Account Switching, User Sign-Out, and Server Deauthorization (401)

1. **Triggers**:
   * User-initiated logout: UI calls `await client.signOut(reason: .userInitiated)`.
   * Server-forced deauthorization: `MixinClient` observes `HTTPClient.fatalEvents()` and `WebSocketClient` events internally:
     * `.clockSkewDetected` -> stops network access and emits `LifecycleEvent.clockSkewDetected` (does **not** sign out).
     * `.unauthorized` / `.handshakeFailed(.invalidAuthorization)` -> automatically triggers `await signOut(reason: .sessionRevoked(...))`.
2. **Single-flight, idempotent sign-out sequence inside `MixinClient`**:
   * Concurrent 401s or repeated taps coalesce onto a single sign-out task.
   * Step 1: Record the sign-out reason in the account's `general.log` before attempting to acquire the lock, even during login checks.
   * Step 2: Under the lock, set `status = .invalidating`, reject new operations and resume waiters.
   * Step 3: Disconnect the WebSocket, tear down messaging and stop managed tasks.
   * Step 4: Erase per-session state (`participantSessions.clearSentSenderKey`, delete PIN iterator property, `userDefaults.crypto.clearAll()`), then close `StorageCluster`.
   * Step 5: Clear persisted credentials via `authenticator.signOut()`, with the session secret removed last. If this fails, the account remains signed in. `ProcessLockManager` releases the lock and reactivates the client with a new lease, so sign-out can be retried. Messaging stays stopped until the next launch uploads new Signal keys. If it succeeds, delete `signal.db` and its companion files.
   * Step 6: Record the result and await queued writes before invalidation. Failures, including lock timeouts, also flush the account log.
   * Step 7: Set `status = .invalidated`, finish `events()`, emit `.invalidated(reason)` on `lifecycleEvents()`, then finish `lifecycleEvents()`.
3. **Host transition to Onboarding (without dropping the kernel lock)**:
   * `AppSessionHost` observes `.invalidated(reason)`, performs host-level cleanup (`WKWebsiteDataStore`, WalletConnect, badge = 0, unregister remote notifications, end active calls, analytics reset), drops its reference to the old `MixinClient`, calls `ProcessLockManager.openOnboardingClient()` on the already-held `ProcessRuntimeLockHandle` (after `commitSignOut` rotated to a standby lease and cleared the participant), and sets `mainWindow.rootViewController = LoginNavigationController(client: onboardingClient)`.
4. **Subsequent Sign-In**:
   * `OnboardingClient.signIn(...)` replaces `signal.db` with an empty one in case the last sign-out was skipped or incomplete, persists the new account, flushes `login.log`, rotates the lease via `ProcessLockManager.commitSignIn(...)`, invalidates itself, and returns a brand-new `MixinClient` (`wantsMessagingRunning == false`) for `CheckSessionEnvironmentViewController`.

### Scenario 7: Before First Unlock (Device Rebooted, Still Locked)

1. **Notification Service Extension**:
   * `NotificationExtensionClient` attempts `tryAcquire` / Keychain / SQLite access.
   * Any BFU failure maps cleanly to `ExtensionDegradedReason.protectedDataUnavailable` (no crash, no Bugsnag/Crashlytics noise).
   * [NotificationService.swift](../../MixinNotificationService/NotificationService.swift) immediately calls `contentHandler(raw)` to display the basic notification payload.
2. **Main App**:
   * `ProcessLockManager` never force-unwraps `AppGroupContainer.resolve` and never crashes on `protectedDataUnavailable`.
   * `Authenticator` always validates Keychain before returning `.signedOut`, so empty BFU `UserDefaults` is never misinterpreted as logged out.
   * **Silent Push in BFU**: catches `.protectedDataUnavailable` and immediately invokes `completionHandler(.noData)`.
   * **PushKit in BFU**: synchronously reports CallKit from payload (iOS 13+ compliance), then catches `.protectedDataUnavailable` during async validation and cleanly ends the call + releases the keep-alive token.
   * **Foreground / Prewarm in BFU**: `ProcessLockManager` enters `.protectedDataUnavailable`, keeps the neutral screen, observes `UIApplication.protectedDataDidBecomeAvailableNotification`, and automatically retries lock acquisition once the user unlocks the device.

---

## 8. View Controller Integration Examples

```swift
@MainActor
final class HomeViewController: UIViewController {

    private let client: MixinClient
    private var loadTask: Task<Void, Never>?
    private var observeTask: Task<Void, Never>?

    init(client: MixinClient) {
        self.client = client
        super.init(nibName: nil, bundle: nil)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        observeClientEvents()
        reloadConversations()
    }

    func reloadConversations() {
        loadTask?.cancel()
        loadTask = Task {
            do {
                let conversations = try await client.conversations.fetchAll()
                display(conversations)
            } catch {
                guard !MixinClientError.isLifecycleInterruption(error) else { return }
                showError(error)
            }
        }
    }

    func refreshCircle(id: String) {
        Task {
            do {
                let response = try await client.http.circles(id: id)
                let circle = Circle(
                    circleID: response.circleID,
                    name: response.name,
                    createdAt: response.createdAt,
                )
                try await client.circles.save(circle)
                updateCircle(circle)
            } catch {
                guard !MixinClientError.isLifecycleInterruption(error) else { return }
                showError(error)
            }
        }
    }

    private func observeClientEvents() {
        observeTask = Task {
            // Survives background/foreground cycles; ends automatically when this account signs out.
            for await event in await client.lifecycleEvents() {
                if case .didResumeAccess = event {
                    reloadConversations()
                }
            }
        }
    }

}
```

---

## 9. Extension Integrations (Implemented)

### Critical Error Reporting (`MixinReporting`)

Link `MixinReporting` in the Main App, Notification Service Extension, and Share Extension. Call `ErrorReporting.start(process:)` on the main actor at process startup with `.mainApp`, `.notificationService`, or `.shareExtension`. Its background queue reports handled errors to Bugsnag and Crashlytics without acquiring the App Group lease.

The Main App alone owns `EventReporting` for Firebase Analytics and AppsFlyer. Extensions have no dependency on this event API.

### Notification Service Extension (`NotificationExtensionClient`)

1. Share one lazily cached `NotificationExtensionClient(reporter:)` across all `NotificationService` instances in the process (do not cache failed BFU initialization).
2. In `didReceive(_:withContentHandler:)`, track each push by a unique `operationID: UUID` on the `NotificationService` instance and call `await client.processNotification(operationID:messageID:conversationID:timeout:)` (or `withSession(operationID:timeout:operation:)`).
   * Overlapping pushes in the same process share one reference-counted `SignedInRuntime` (one `ProcessRuntimeLock`, one `StorageCluster`, one `WebSocketClient`, one `ReceivePipeline`).
   * Cross-process contention uses non-blocking `tryAcquire(owner: .notificationService)` and observes `.mainAppDidRequestLock`.
   * Earlier pushes return and deliver immediately once ready; the last active push awaits graceful ACK flush, full teardown, SQLite close, and lock release before returning.
3. In `serviceExtensionTimeWillExpire()`, cancel all active tasks tracked by that instance so their cancellation handlers synchronously call `client.cancelForExpiration(operationID:)`.
   * Cancels only the expiring operation while other non-expired pushes remain active; invokes `SuspensionGate.interrupt()` (revoking the lease and posting the GRDB suspend notification) only when no non-expired pushes remain.
4. Handle `NotificationOutcome`:
   * `.contentReady(payload)`: build `UNMutableNotificationContent` from `payload.message`, `payload.conversation`, `payload.sender`, and `payload.unreadCount`.
   * `.noNewMessage(unreadCount)`: attach badge count to raw content.
   * `.degraded(reason)`: deliver raw content immediately without further shared storage access (report only `.failed(error)`).

`NotificationSession.attachmentPreviews` reserves an optional `AttachmentPreviewProvider` for bounded image or video previews. It is currently `nil`. The extension does not start the transfer pipeline or fetch preview media.

### Share Extension (`ShareExtensionClient`)

1. Instantiate `let client = try ShareExtensionClient(reporter: reporter)`.
2. On presentation, call `await client.openSession()`:
   * `.active(session)`:
     * Observe `session.preemptionEvents()` and yield promptly via `await client.close()` for `.preemptedByMainApp` or `.requiresUpdate`.
     * Load recipients from `session.userStore.conversations.fetchAll()` and `session.userStore.users.fetchContacts()`.
     * On send, call `try await session.enqueueSharedItems(...)` followed by `try await session.drainOutgoingMessages(until: deadline)`. Unfinished jobs on `.deadlineReached` remain persisted for the Main App.
     * **Always `await client.close()` before calling `extensionContext.completeRequest` or `cancelRequest`**.
   * `.lockBusy(session)`: another process owns the runtime, e.g. the Main App during a call in background.
     1. Load recipients inside `session.withReadOnlyUserStore(_:)`. The connection and the shared storage lock are released when it returns, and are not held while the user picks a recipient.
     2. On send, call `try await session.stage(...)`. It converts the media and writes a manifest to `Documents/<identityNumber>/PendingShares/<id>.partial/`, then renames the directory to `<id>`.
     3. Call `openSession()` again. If it returns `.active`, send with `enqueuePendingShares()` and `drainOutgoingMessages(until:)`.
     4. Otherwise `await share.deliver()`. It posts `.didStagePendingShare` and waits 3 seconds for the Main App to accept, 10 seconds in total for it to send.
     5. If the share is still `.staged` or `.accepted`, try step 3 once more, then ask the user to open the Main App. Done keeps the share, Cancel calls `share.withdraw()`.
   * `.degraded(_)`: cancel the extension request immediately without further shared storage access.

`MixinClient` enqueues staged shares on every activation, and on `.didStagePendingShare` while it's active. It replies with one notification per status, named with the share ID (`PendingShareStatus`): `.accepted`, `.enqueued`, `.sent` or `.rejected`.

* Files are the source of truth, notifications only tell when to look at them. `.sent` is the exception, since it leaves no file.
* Accepting renames `<id>` to `<id>.accepted`, withdrawing renames it to `<id>.partial`. Only one of them succeeds, so a withdrawn share is never sent.
* Message IDs are decided on staging, so an interrupted attempt never sends a message twice.
* Invalid shares are rejected, others are kept until they are enqueued. Sign-out removes them all.

---

## 10. Key Files

| Area | Path |
| :--- | :--- |
| Process profile | [ProcessProfile.swift](Sources/MixinFoundation/ProcessLock/ProcessProfile.swift) |
| Kernel process locks (`O_SHLOCK` / `O_EXLOCK`) | [ProcessLock.swift](Sources/MixinFoundation/ProcessLock/ProcessLock.swift), [ProcessLockHandle.swift](Sources/MixinFoundation/ProcessLock/ProcessLockHandle.swift), [ProcessRuntimeLock.swift](Sources/MixinFoundation/ProcessLock/ProcessRuntimeLock.swift) |
| Revocable in-process lease | [ExclusiveLease.swift](Sources/MixinFoundation/ProcessLock/ExclusiveLease.swift) |
| Darwin notifications | [DarwinNotificationCenter.swift](Sources/MixinFoundation/ProcessLock/DarwinNotificationCenter.swift) |
| `UserDefaults` & logging | [AppGroupUserDefaults.swift](Sources/MixinFoundation/UserDefaults/AppGroupUserDefaults.swift), [AccountUserDefaults.swift](Sources/MixinFoundation/UserDefaults/AccountUserDefaults.swift), [UserDefaultsService.swift](Sources/MixinClient/UserDefaultsService.swift), [MixinLogger.swift](Sources/MixinFoundation/Logging/MixinLogger.swift) |
| Lease-guarded Keychain & Auth | [AppGroupKeychain.swift](Sources/MixinAuth/AppGroupKeychain.swift), [Authenticator.swift](Sources/MixinAuth/Authenticator.swift) |
| `NSFileCoordinator` GRDB setup | [DatabaseConfiguration.swift](Sources/MixinStorage/DatabaseConfiguration.swift), [StorageCluster.swift](Sources/MixinStorage/StorageCluster.swift) |
| Messaging core & pipelines | [MessagingEngine.swift](Sources/MessagingEngine/MessagingEngine.swift), [SendPipeline.swift](Sources/MessagingEngine/Send/SendPipeline.swift), [AttachmentTransferPipeline.swift](Sources/MessagingEngine/Attachments/AttachmentTransferPipeline.swift) |
| Main App client & internal runtime | [MixinClient.swift](Sources/MixinClient/MixinClient.swift), [SignedInRuntime.swift](Sources/MixinClient/Internal/SignedInRuntime.swift), [SuspensionGate.swift](Sources/MixinClient/Internal/SuspensionGate.swift) |
| Extension clients & sessions | [NotificationExtensionClient.swift](Sources/MixinClient/NotificationExtensionClient.swift), [ShareExtensionClient.swift](Sources/MixinClient/ShareExtensionClient.swift) |
| Error reporting | [ErrorReporting.swift](Sources/MixinReporting/ErrorReporting.swift) |
