# Real-Time IoT Device Monitoring Dashboard

A Flutter monitoring dashboard for a field supervisor tracking **15 independent IoT devices** (`DEVICE_01`–`DEVICE_15`), each generating **50 sensor readings/second** (**750 readings/second** total), with per-device offline buffering (`ListQueue`), backlog recovery, missing-sequence gap rendering, and a dedicated **Offline Storage & Sync** view.

---

## Features

- **15 Independent 50 Hz Simulators**: Drift-compensated 20 ms slot scheduler (`Stopwatch` + anchor timestamp) with monotonic per-device sequence numbers and immutable `deviceTimestamp`s.
- **Per-Device Offline Buffering (`ListQueue`)**: Each device has its own `Switch` in the card header. Turning a device offline buffers its 50 Hz readings in a per-device `ListQueue<SensorReading>` without stopping generation or affecting the other 14 devices.
- **Tablet Network Awareness (`connectivity_plus`)**: Detects the supervisor tablet's own Wi-Fi / Mobile Data state (`NET ON` / `NET OFF` badge + floating toast notifications) independently from field device states.
- **Offline Storage & Sync Screen**: Dedicated second page listing pending offline backlogs (device ID, count, sequence range, timestamp range), outage/sync history, an `Auto-Sync on Reconnect` toggle, and a manual **Sync Offline Data** button.
- **Robust Data Processing**: Stamps dashboard `receivedTimestamp`, deduplicates in $O(1)$, inserts out-of-order backlog readings chronologically by `deviceTimestamp`, detects/heals unresolved sequence gaps, and bounds history to a 10-second sliding window.
- **Smooth 25 Hz Batched UI**: `MonitoringProvider` batches dirty `DeviceSnapshot`s every 40 ms (25 Hz), `DeviceCard` uses `Selector` for per-card rebuilds, and `SensorLineChart` uses `RepaintBoundary` + `CustomPainter` to draw visible gaps (never flat lines) across missing sequences.

---

## Architecture & Data Flow

```text
DeviceSimulator (15 nodes × 50 Hz = 750/s, pure generation)
   │  Stream<SensorReading>
   ▼
ConnectionSimulator (per-device ONLINE/OFFLINE + ListQueue<SensorReading> backlog)
   │  onDeliverReading (immediate when ONLINE; FIFO flush on reconnect/sync)
   ▼
DataProcessor (receivedTimestamp, O(1) dedup, chronological insert, gap detection/healing, 10s window)
   │  dirty device snapshots
   ▼
MonitoringProvider (25 Hz / 40 ms UI batcher + connectivity_plus host network monitor)
   │  Selector<MonitoringProvider, DeviceSnapshot>
   ▼
MonitoringDashboard ──► DeviceCard ──► SensorLineChart (RepaintBoundary + CustomPainter)
        │
        └──► OfflineBacklogScreen (Pending backlogs, Outage history, Sync Offline Data)
```

---

## How to Run & Test

```bash
flutter pub get
flutter run          # Run on Android tablet/phone or Linux/macOS/Windows desktop
flutter test         # Run unit, widget, connectivity, and benchmark tests (26 tests)
flutter analyze      # Run static analysis
```

---

## How Key Mechanisms Work

- **50 Hz Generation Without Drift**: `DeviceSimulator` anchors to a `Stopwatch` and emits readings for elapsed 20 ms slots (`deviceTimestamp = startTime + seq * 20ms`), preserving monotonic sequence numbers even under OS/GC scheduling jitter.
- **In-Memory Offline Buffering (`ListQueue`)**: `DeviceSimulator` never stops when a device is offline. `ConnectionSimulator` enqueues offline readings into that device's `ListQueue` ($O(1)$ `addLast` / `removeFirst`) and flushes them in FIFO order upon reconnection or manual sync.
- **Backlog Placement & Gap Rendering**: `DataProcessor` orders readings by `deviceTimestamp` (never overwriting newer values with older backlog data) and tracks skipped sequences in `unresolvedMissingSequences`. `SensorLineChartPainter` splits readings into contiguous segments (`curr.sequenceNumber == prev.sequenceNumber + 1`) so missing intervals always render as actual gaps—never flat lines—and heal if delayed readings arrive.

---

## Contributions & Reflection

- **AI-Assisted Parts**:
  Initial project structure, unit test boilerplate, `CustomPainter` chart scaffolding, and core simulation/data-processing scaffolding.
- **Personally Implemented / Modified Parts**:
  Manual per-device header `Switch` UX on `DeviceCard`, the `OfflineBacklogScreen` inspection and manual sync flow, tablet Wi-Fi status badge and floating `SnackBar` toast behavior (decoupled from field device states), `ConnectionSimulator` behavior tuning (`autoDisconnectEnabled = false`, `autoSyncOnReconnect = false`), and full code review/verification.
- **Genuine Bugs Encountered & Fixed**:
  1. **Unintended Auto-Disconnect & Auto-Sync (`ConnectionSimulator`)**: `autoDisconnectEnabled` and `autoSyncOnReconnect` defaulted to `true`, causing devices to disconnect randomly and flush buffered data before it could be inspected on the Offline Storage & Sync screen. Setting both to `false` made per-device offline buffering and manual sync deterministic.
  2. **`AppBar` `RenderFlex` Overflow (`MonitoringDashboard`)**: On narrower viewports, the `AppBar` title `Row` overflowed by 240 px on the right. Fixed by wrapping the title `Column` in `Expanded` with `TextOverflow.ellipsis`, using a compact `Badge` + `IconButton` for Offline Storage & Sync, and adding a 360 px narrow-screen widget test to guard against regressions.
- **What I Would Do With One More Day**:
  - **SQLite Persistent Offline Storage**: Replace/back the in-memory `ListQueue` with an abstract `BacklogStore` and a SQLite implementation (`sqflite` / `sqflite_common_ffi`) using batched transactions (e.g., flushing every 250–500 ms) so buffered offline readings survive app restarts/crashes without blocking the UI at 50 Hz.
  - **Background Isolate for High-Rate Ingestion**: Move `DeviceSimulator` and `DataProcessor` into a dedicated Dart `Isolate` to scale smoothly to 100+ devices.
  - **Latency & Diagnostics Drawer**: Add a per-device detail view showing `receivedTimestamp - deviceTimestamp` delivery latency and packet-loss metrics.
