# B1 – Life of One Reading

## 1. Reading Generation

**File:** `lib/services/device_simulator.dart`

The reading lifecycle starts inside `DeviceSimulator`.

- `generateNext()` (lines 33–44) generates a sensor reading for a device.
- It increments the device's sequence number (line 34).
- It calculates the sensor value (line 36).
- It creates a `SensorReading` containing the device ID, sequence number, device timestamp and sensor value (lines 38–43).
- Each device generates readings at a 20 ms interval, which means 50 readings per second per device.

The `_onTick()` function (lines 179–182) calls `_emitDueSlots()` (lines 184–208). This generates readings for the due sampling slots and adds them to the readings stream.

## 2. Normal Reading – Device Is Online

**Files:**
- `lib/services/device_simulator.dart`
- `lib/services/connection_simulator.dart`
- `lib/providers/monitoring_provider.dart`

The `MonitoringProvider` subscribes to the device simulator's readings stream and forwards each generated reading to `ConnectionSimulator`.

- Stream subscription: `monitoring_provider.dart`, lines 41–43.
- `handleGeneratedReading()`: `connection_simulator.dart`, lines 195–235.

When the device is online, `handleGeneratedReading()` immediately calls `onDeliverReading` (line 234).

The provider's `_handleDeliveredReading()` function (lines 216–219) forwards the reading to `DataProcessor.ingest()`.

## 3. Offline Reading – Buffering and Backlog Sync

**File:** `lib/services/connection_simulator.dart`

When a device is offline, its generated reading is stored in that device's own FIFO backlog.

- Each device has a `ListQueue<SensorReading>` (lines 8–26).
- `handleGeneratedReading()` adds offline readings using `addLast()` (lines 227–232).
- When the device reconnects, `_transitionToOnline()` (lines 371–389) can automatically synchronize its backlog.
- `syncDeviceBacklog()` (lines 317–333) removes readings using `removeFirst()` and delivers them in FIFO order.

The original `deviceTimestamp` remains part of the reading. When `DataProcessor.ingest()` receives it, the processor adds a separate `receivedTimestamp`. Therefore, the original generation time is not replaced by the arrival time.

## 4. Processing and Chronological Ordering

**File:** `lib/services/data_processor.dart`

The `ingest()` function (lines 73–135) processes incoming readings.

1. It checks whether the device is known.
2. It stamps the reading with its received timestamp (line 77).
3. It checks for duplicate or permanently lost sequence numbers (lines 80–85).
4. It detects missing sequence numbers when a higher sequence arrives (lines 98–110).
5. It inserts the reading chronologically (line 113).
6. It updates the latest reading only when the incoming sequence is newer (lines 116–120).
7. It maintains bounded reading history (lines 127–128).

`_insertChronologically()` (lines 217–237) inserts late readings in the correct chronological position. This is important because a reading delivered after reconnection may have an older device timestamp than readings already received.

## 5. Duplicate Reading – Rejecting Repeated Data

**File:** `lib/services/data_processor.dart`

Inside `ingest()` (lines 80–85), the processor checks whether the sequence number has already been seen or is marked permanently lost.

If it is a duplicate, the processor increments the duplicate counter and returns `IngestResult.duplicate`.

This prevents the same sequence number from being processed twice.

## 6. Permanently Lost Reading – Keeping the Gap

**Files:**
- `lib/services/connection_simulator.dart`
- `lib/services/data_processor.dart`
- `lib/widgets/sensor_line_chart.dart`

When a reading is intentionally dropped, `handleGeneratedReading()` checks `dropRemaining` (lines 200–205).

The reading is:
- Not added to the offline backlog.
- Not delivered to `DataProcessor`.
- Counted as permanently lost.
- Reported through the permanent-loss callback.

The provider connects this callback to `DataProcessor.markPermanentlyLost()` in `monitoring_provider.dart` (line 33).

`markPermanentlyLost()` in `data_processor.dart` (lines 192–198) records the sequence number as permanently lost and unresolved.

### How the graph displays the gap

**File:** `lib/widgets/sensor_line_chart.dart`

`buildContiguousSegments()` (lines 9–28) groups readings into consecutive sequence-number segments.

It checks whether:

`curr.sequenceNumber == prev.sequenceNumber + 1`

If the sequence numbers are not consecutive, it starts a new segment instead of joining the readings.

`SensorLineChartPainter.paint()` (lines 93–153) draws each segment separately:
- A single-reading segment is drawn as a dot (lines 139–141).
- A segment with multiple readings is drawn as a path (lines 144–151).

Therefore, if sequence 4 is permanently lost, the graph can show sequence 1–3 and sequence 5–6 as separate line segments. It does not connect sequence 3 directly to sequence 5.

The painter uses `deviceTimestamp` for the X-axis position (lines 114–123), preserving the reading's original time position.

## 7. UI Update

**File:** `lib/providers/monitoring_provider.dart`

The UI does not need to rebuild for every incoming reading.

- `uiRefreshInterval` is 40 ms, equivalent to 25 UI notifications per second.
- `_flushUiBatch()` (lines 226–259) builds device snapshots and summary information.
- It calls `notifyListeners()` (line 258) to update the UI.

The chart uses `RepaintBoundary` around `CustomPaint` in `sensor_line_chart.dart` (lines 53–69).

`shouldRepaint()` (lines 155–161) checks whether the readings, time window or line color have changed before requesting another paint.

## Complete Reading Flow

**DeviceSimulator → ConnectionSimulator → DataProcessor → MonitoringProvider → UI**

For an offline reading, the flow includes an additional step:

**DeviceSimulator → ConnectionSimulator Backlog → Reconnection → DataProcessor → MonitoringProvider → UI**

For a permanently lost reading:

**ConnectionSimulator Drop → Permanent-Loss Callback → DataProcessor → Missing Sequence Tracking → Graph Gap**

The main idea is that every reading has its own sequence number and original device timestamp. The system uses these to identify duplicates, detect missing readings, process late arrivals and display gaps correctly.