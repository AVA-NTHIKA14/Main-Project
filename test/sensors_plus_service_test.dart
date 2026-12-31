import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:road_loop/sensors.dart';
import 'package:road_loop/sync.dart';
import 'package:sensors_plus/sensors_plus.dart';

void main() {
  late StreamController<AccelerometerEvent> accelerometer;
  late StreamController<GyroscopeEvent> gyroscope;
  late SensorsPlusSensorService service;

  setUp(() {
    accelerometer = StreamController<AccelerometerEvent>.broadcast();
    gyroscope = StreamController<GyroscopeEvent>.broadcast();
    service = SensorsPlusSensorService(
      accelerometerStreamFactory: (_) => accelerometer.stream,
      gyroscopeStreamFactory: (_) => gyroscope.stream,
    );
  });

  tearDown(() async {
    await service.dispose();
    await accelerometer.close();
    await gyroscope.close();
  });

  test('converts hardware events and preserves independent timestamps', () async {
    final accelerationEvents = <SensorEvent>[];
    final rotationEvents = <SensorEvent>[];
    final accelerationTimestamp = DateTime.utc(2026, 12, 29, 9, 30);
    final rotationTimestamp = accelerationTimestamp.add(
      const Duration(milliseconds: 7),
    );
    service.accelerometerEvents.listen(accelerationEvents.add);
    service.gyroscopeEvents.listen(rotationEvents.add);

    await service.start();
    accelerometer.add(
      AccelerometerEvent(1.25, -2.5, 9.75, accelerationTimestamp),
    );
    gyroscope.add(GyroscopeEvent(.1, -.2, .3, rotationTimestamp));
    await Future<void>.delayed(Duration.zero);

    expect(accelerationEvents, hasLength(1));
    expect(accelerationEvents.single.value.x, 1.25);
    expect(accelerationEvents.single.value.y, -2.5);
    expect(accelerationEvents.single.value.z, 9.75);
    expect(rotationEvents, hasLength(1));
    expect(rotationEvents.single.value.x, .1);
    expect(rotationEvents.single.value.y, -.2);
    expect(rotationEvents.single.value.z, .3);
    expect(accelerationEvents.single.timestamp, accelerationTimestamp);
    expect(rotationEvents.single.timestamp, rotationTimestamp);
    expect(accelerationEvents.single.elapsed, isA<Duration>());
    expect(rotationEvents.single.elapsed, isA<Duration>());
  });

  test('timestamped hardware events reach SensorFusionService', () async {
    final gps = MockGPSService();
    final fusion = SensorFusionService(
      sensorService: service,
      gpsService: gps,
      tripRepository: InMemoryTripRepository(),
      windowSize: 100,
    );
    final readings = <SensorReading>[];
    fusion.readings.listen(readings.add);

    await fusion.start(tripId: 'hardware-trip');
    final timestamp = DateTime.now();
    accelerometer.add(AccelerometerEvent(1, 2, 3, timestamp));
    gyroscope.add(GyroscopeEvent(.1, .2, .3, timestamp));
    gps.emit(
      GpsReading(
        latitude: 12.9,
        longitude: 77.5,
        accuracy: 3,
        speedMps: 5,
        timestamp: DateTime.now(),
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(readings, isNotEmpty);
    expect(readings.last.accelerometerEvent?.value.z, 3);
    expect(readings.last.gyroscopeEvent?.value.y, .2);
    expect(readings.last.accelerometerEvent?.timestamp, timestamp);
    expect(readings.last.gyroscopeEvent?.timestamp, timestamp);
    await fusion.dispose();
    await gps.dispose();
  });

  test('sensor timestamps and raw axes survive pending queue serialization', () {
    final timestamp = DateTime.utc(2026, 12, 29, 9, 30);
    final reading = SensorReading(
      accelerometer: const Vector3(4, 5, 6),
      gyroscope: const Vector3(.4, .5, .6),
      gps: GpsReading(
        latitude: 12.9,
        longitude: 77.5,
        accuracy: 3,
        speedMps: 5,
        timestamp: timestamp,
      ),
      speedMps: 5,
      timestamp: timestamp,
      accelerometerEvent: SensorEvent(
        value: const Vector3(1, 2, 3),
        elapsed: const Duration(milliseconds: 250),
        timestamp: timestamp,
      ),
      gyroscopeEvent: SensorEvent(
        value: const Vector3(.1, .2, .3),
        elapsed: const Duration(milliseconds: 257),
        timestamp: timestamp.add(const Duration(milliseconds: 7)),
      ),
    );
    final item = PendingSyncItem(id: 'sensor-reading', reading: reading);
    final restored = PendingSyncItem.fromJson(item.toJson()).reading;

    expect(restored.accelerometerEvent?.value.x, 1);
    expect(restored.accelerometerEvent?.timestamp, timestamp);
    expect(restored.accelerometerEvent?.elapsed, const Duration(milliseconds: 250));
    expect(
      restored.gyroscopeEvent?.timestamp,
      timestamp.add(const Duration(milliseconds: 7)),
    );
    expect(restored.gyroscopeEvent?.value.z, .3);
  });

  test('start, pause, resume, and stop manage subscriptions without duplicates', () async {
    var accelerometerListenCount = 0;
    var gyroscopeListenCount = 0;
    final accel = StreamController<AccelerometerEvent>.broadcast(
      onListen: () => accelerometerListenCount++,
    );
    final gyro = StreamController<GyroscopeEvent>.broadcast(
      onListen: () => gyroscopeListenCount++,
    );
    final testService = SensorsPlusSensorService(
      accelerometerStreamFactory: (_) => accel.stream,
      gyroscopeStreamFactory: (_) => gyro.stream,
    );

    await testService.start();
    await testService.start();
    expect(testService.lifecycle, SensorLifecycle.running);
    expect(accelerometerListenCount, 1);
    expect(gyroscopeListenCount, 1);

    await testService.pause();
    expect(testService.lifecycle, SensorLifecycle.paused);
    await testService.resume();
    expect(testService.lifecycle, SensorLifecycle.running);
    expect(accelerometerListenCount, 2);
    expect(gyroscopeListenCount, 2);

    await testService.stop();
    expect(testService.lifecycle, SensorLifecycle.stopped);
    await testService.dispose();
    await accel.close();
    await gyro.close();
  });

  test('forwards stream errors to vector consumers', () async {
    final errors = <Object>[];
    service.accelerometerStream.listen((_) {}, onError: errors.add);
    await service.start();
    accelerometer.addError(StateError('sensor unavailable'));
    await Future<void>.delayed(Duration.zero);

    expect(errors, hasLength(1));
    expect(errors.single, isA<StateError>());
  });

  test('stop cancels sensor subscriptions', () async {
    var accelerometerCanceled = false;
    var gyroscopeCanceled = false;
    final accel = StreamController<AccelerometerEvent>.broadcast(
      onCancel: () => accelerometerCanceled = true,
    );
    final gyro = StreamController<GyroscopeEvent>.broadcast(
      onCancel: () => gyroscopeCanceled = true,
    );
    final testService = SensorsPlusSensorService(
      accelerometerStreamFactory: (_) => accel.stream,
      gyroscopeStreamFactory: (_) => gyro.stream,
    );

    await testService.start();
    await testService.stop();

    expect(accelerometerCanceled, isTrue);
    expect(gyroscopeCanceled, isTrue);
    await testService.dispose();
    await accel.close();
    await gyro.close();
  });
}
