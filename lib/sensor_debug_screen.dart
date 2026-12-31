import 'dart:async';

import 'package:flutter/material.dart';

import 'sensors.dart';

/// Temporary hardware diagnostic screen. Pass the same service used by fusion.
class SensorDebugScreen extends StatefulWidget {
  const SensorDebugScreen({
    super.key,
    required this.sensorService,
    this.disposeSensorServiceOnExit = false,
  });

  final SensorsPlusSensorService sensorService;
  final bool disposeSensorServiceOnExit;

  @override
  State<SensorDebugScreen> createState() => _SensorDebugScreenState();
}

class _SensorDebugScreenState extends State<SensorDebugScreen> {
  StreamSubscription<SensorEvent>? _accelerometerSub;
  StreamSubscription<SensorEvent>? _gyroscopeSub;
  SensorEvent? _accelerometer;
  SensorEvent? _gyroscope;
  String? _error;

  @override
  void initState() {
    super.initState();
    _accelerometerSub = widget.sensorService.accelerometerEvents.listen(
      (event) {
        if (mounted) setState(() => _accelerometer = event);
      },
      onError: (Object error) {
        if (mounted) setState(() => _error = error.toString());
      },
    );
    _gyroscopeSub = widget.sensorService.gyroscopeEvents.listen(
      (event) {
        if (mounted) setState(() => _gyroscope = event);
      },
      onError: (Object error) {
        if (mounted) setState(() => _error = error.toString());
      },
    );
  }

  @override
  void dispose() {
    unawaited(_accelerometerSub?.cancel());
    unawaited(_gyroscopeSub?.cancel());
    if (widget.disposeSensorServiceOnExit) {
      unawaited(widget.sensorService.dispose());
    }
    super.dispose();
  }

  Future<void> _start() async {
    try {
      await widget.sensorService.start();
      if (mounted) setState(() => _error = null);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _pauseOrResume() async {
    try {
      if (widget.sensorService.lifecycle == SensorLifecycle.running) {
        await widget.sensorService.pause();
      } else {
        await widget.sensorService.resume();
      }
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _stop() async {
    await widget.sensorService.stop();
    if (!mounted) return;
    setState(() {
      _accelerometer = null;
      _gyroscope = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final lifecycle = widget.sensorService.lifecycle;
    return Scaffold(
      appBar: AppBar(title: const Text('Motion sensor diagnostics')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('State: ${lifecycle.name}'),
          const SizedBox(height: 16),
          _ReadingCard(
            title: 'Accelerometer (m/s², includes gravity)',
            event: _accelerometer,
          ),
          _ReadingCard(title: 'Gyroscope (rad/s)', event: _gyroscope),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: lifecycle == SensorLifecycle.running ? null : _start,
                child: const Text('Start'),
              ),
              OutlinedButton(
                onPressed: lifecycle == SensorLifecycle.stopped
                    ? null
                    : _pauseOrResume,
                child: Text(
                  lifecycle == SensorLifecycle.paused ? 'Resume' : 'Pause',
                ),
              ),
              OutlinedButton(
                onPressed: lifecycle == SensorLifecycle.stopped ? null : _stop,
                child: const Text('Stop'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReadingCard extends StatelessWidget {
  const _ReadingCard({required this.title, required this.event});

  final String title;
  final SensorEvent? event;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (event == null)
            const Text('Waiting for a reading…')
          else ...[
            Text('X: ${event!.value.x.toStringAsFixed(5)}'),
            Text('Y: ${event!.value.y.toStringAsFixed(5)}'),
            Text('Z: ${event!.value.z.toStringAsFixed(5)}'),
            Text('Captured: ${event!.timestamp.toIso8601String()}'),
            Text('Elapsed: ${event!.elapsed.inMicroseconds} μs'),
          ],
        ],
      ),
    ),
  );
}
