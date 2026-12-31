import 'package:flutter/material.dart';

import 'background_tracking_service.dart';
import 'design_system.dart';
import 'permissions.dart';
import 'sync.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({
    super.key,
    this.name = 'RoadSense driver',
    this.email = 'driver@example.com',
    this.userId,
    this.permissionService,
    this.trackingService,
    this.onSignOut,
  });

  final String name;
  final String email;
  final String? userId;
  final PermissionService? permissionService;
  final BackgroundTrackingService? trackingService;
  final Future<void> Function()? onSignOut;

  @override
  Widget build(BuildContext context) => Material(
    color: RoadSenseColors.canvas,
    child: ListView(
      padding: const EdgeInsets.all(RoadSenseSpacing.md),
      children: [
        Text('Profile', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: RoadSenseSpacing.lg),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const CircleAvatar(
            backgroundColor: RoadSenseColors.tealSoft,
            child: Icon(Icons.person, color: RoadSenseColors.teal),
          ),
          title: Text(name, style: Theme.of(context).textTheme.titleMedium),
          subtitle: Text(email),
        ),
        const SizedBox(height: RoadSenseSpacing.lg),
        if (trackingService != null) ...[
          _BackgroundSensingCard(
            trackingService: trackingService!,
            userId: userId,
          ),
          const SizedBox(height: RoadSenseSpacing.lg),
        ],
        Text(
          'Contribution summary',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: RoadSenseSpacing.sm),
        const _SummaryRow(
          icon: Icons.route_outlined,
          label: 'Trips',
          value: '2',
        ),
        const _SummaryRow(
          icon: Icons.flag_outlined,
          label: 'Reports',
          value: '1',
        ),
        const _SummaryRow(
          icon: Icons.verified_outlined,
          label: 'Verified contributions',
          value: '1',
        ),
        const SizedBox(height: RoadSenseSpacing.lg),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SettingsScreen(
                permissionService: permissionService,
                trackingService: trackingService,
                userId: userId,
                onSignOut: onSignOut,
              ),
            ),
          ),
          icon: const Icon(Icons.settings_outlined),
          label: const Text('Settings'),
        ),
        if (onSignOut != null) ...[
          const SizedBox(height: RoadSenseSpacing.sm),
          OutlinedButton.icon(
            onPressed: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: const Text('Sign out?'),
                  content: const Text(
                    'You will be returned to the welcome screen.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      child: const Text('Sign out'),
                    ),
                  ],
                ),
              );
              if (confirmed == true) {
                await onSignOut!();
              }
            },
            icon: const Icon(Icons.logout),
            label: const Text('Sign out'),
          ),
        ],
      ],
    ),
  );
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.icon,
    required this.label,
    required this.value,
  });
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon, color: RoadSenseColors.muted),
    title: Text(label),
    trailing: Text(value, style: Theme.of(context).textTheme.titleMedium),
  );
}

class _BackgroundSensingCard extends StatelessWidget {
  const _BackgroundSensingCard({
    required this.trackingService,
    this.userId,
  });

  final BackgroundTrackingService trackingService;
  final String? userId;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: trackingService,
    builder: (context, _) {
      final status = trackingService.status;
      final tone = status.running
          ? StatusTone.good
          : status.hasLocationPermission
          ? StatusTone.warning
          : StatusTone.error;
      final stateLabel = status.traveling
          ? 'Traveling · collecting'
          : status.running
          ? 'Active in background'
          : trackingService.isSupported
          ? 'Paused'
          : 'Android only';

      final lastCoord = status.lastLat != null && status.lastLng != null
          ? '${status.lastLat!.toStringAsFixed(5)}, ${status.lastLng!.toStringAsFixed(5)}'
          : 'Waiting for GPS fix';
      final speedLabel = status.lastSpeedKmh != null
          ? '${status.lastSpeedKmh!.toStringAsFixed(1)} km/h'
          : '—';

      return Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(RoadSenseRadius.lg),
          side: const BorderSide(color: RoadSenseColors.line),
        ),
        child: Padding(
          padding: const EdgeInsets.all(RoadSenseSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Background sensing',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  StatusIndicator(label: stateLabel, tone: tone),
                ],
              ),
              const SizedBox(height: RoadSenseSpacing.sm),
              Text(
                'Automatically detects travel and records motion + GPS data even when the app is minimized or the screen is off.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: RoadSenseSpacing.md),
              Text('Samples recorded: ${status.sampleCount} (${status.queuedCount} queued)'),
              Text('Last location: $lastCoord'),
              Text('Speed: $speedLabel'),
              if (status.tripId.isNotEmpty) Text('Current trip: ${status.tripId}'),
              if (trackingService.lastError != null) ...[
                const SizedBox(height: RoadSenseSpacing.xs),
                Text(
                  trackingService.lastError!,
                  style: const TextStyle(color: RoadSenseColors.red),
                ),
              ],
              const SizedBox(height: RoadSenseSpacing.sm),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: trackingService.busy || !trackingService.isSupported
                        ? null
                        : () => trackingService.setEnabled(
                            !status.running,
                            userId: userId,
                          ),
                    icon: Icon(
                      status.running ? Icons.pause : Icons.play_arrow,
                    ),
                    label: Text(status.running ? 'Pause' : 'Enable'),
                  ),
                  if (trackingService.isSupported &&
                      status.hasLocationPermission &&
                      !status.hasBackgroundLocationPermission)
                    OutlinedButton.icon(
                      onPressed: () =>
                          trackingService.requestBackgroundLocationPermission(),
                      icon: const Icon(Icons.location_searching),
                      label: const Text('Allow all the time'),
                    ),
                  OutlinedButton.icon(
                    onPressed: trackingService.isSupported
                        ? trackingService.refreshStatus
                        : null,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.permissionService,
    this.syncService,
    this.trackingService,
    this.userId,
    this.onSignOut,
  });

  final PermissionService? permissionService;
  final SyncService? syncService;
  final BackgroundTrackingService? trackingService;
  final String? userId;
  final Future<void> Function()? onSignOut;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final PermissionService _permissionService;
  late final SyncService _syncService;
  late final BackgroundTrackingService _trackingService;
  late final bool _ownsTrackingService;
  bool _passiveSensing = true;
  bool _hazardAlerts = true;
  bool _reroutingAlerts = true;
  bool _offlineData = true;
  bool _pendingSync = true;
  String _cacheMessage = '';

  @override
  void initState() {
    super.initState();
    _ownsTrackingService = widget.trackingService == null;
    _trackingService = widget.trackingService ?? BackgroundTrackingService();
    _permissionService =
        widget.permissionService ??
        DevicePermissionService(trackingService: _trackingService);
    _syncService =
        widget.syncService ??
        SyncService(
          store: InMemoryPendingSyncStore(),
          backend: MockSyncBackend(),
        );
    _syncService.initialize();
    _loadTrackingState();
  }

  Future<void> _loadTrackingState() async {
    final enabled = await _trackingService.loadEnabledPreference();
    await _trackingService.refreshStatus();
    if (mounted) {
      setState(() => _passiveSensing = enabled);
    }
  }

  @override
  void dispose() {
    if (_ownsTrackingService) _trackingService.dispose();
    super.dispose();
  }

  Future<void> _request(PermissionType permission) async {
    await _permissionService.request(permission);
    if (mounted) setState(() {});
  }

  Future<void> _deleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete account?'),
        content: const Text(
          'This removes your RoadSense account request. Local data will also be cleared.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Account deletion requested')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(
        RoadSenseSpacing.md,
        0,
        RoadSenseSpacing.md,
        RoadSenseSpacing.lg,
      ),
      children: [
        _sectionTitle(context, 'Detection'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Passive sensing'),
          subtitle: const Text(
            'RoadSense observes motion and GPS conditions automatically while you travel.',
          ),
          value: _passiveSensing,
          onChanged: (value) async {
            setState(() => _passiveSensing = value);
            await _trackingService.setEnabled(value, userId: widget.userId);
          },
        ),
        const ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.tune_outlined),
          title: Text('Sensor preferences'),
          subtitle: Text(
            'Motion and location are used only for road insights.',
          ),
          trailing: Icon(Icons.chevron_right),
        ),
        _sectionTitle(context, 'Privacy'),
        _PermissionTile(
          permission: PermissionType.location,
          service: _permissionService,
          title: 'Location permissions',
          onRequest: _request,
        ),
        _PermissionTile(
          permission: PermissionType.motion,
          service: _permissionService,
          title: 'Motion sensors',
          onRequest: _request,
        ),
        const ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.lock_outline),
          title: Text('Data sharing'),
          subtitle: Text(
            'Your individual trip is not displayed publicly. Shared road insights are reviewed in aggregate.',
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.delete_outline, color: RoadSenseColors.red),
          title: const Text('Delete account'),
          subtitle: const Text(
            'Request removal of your account and associated data.',
          ),
          onTap: _deleteAccount,
        ),
        if (widget.onSignOut != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.logout, color: RoadSenseColors.muted),
            title: const Text('Sign out'),
            subtitle: const Text('Sign out of your RoadSense account.'),
            onTap: () async {
              Navigator.of(context).popUntil((route) => route.isFirst);
              await widget.onSignOut!();
            },
          ),
        _sectionTitle(context, 'Notifications'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Hazard alerts'),
          subtitle: const Text('Get alerts for sufficiently verified hazards.'),
          value: _hazardAlerts,
          onChanged: (value) => setState(() => _hazardAlerts = value),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Rerouting alerts'),
          subtitle: const Text(
            'Be notified when a safer alternative route is available.',
          ),
          value: _reroutingAlerts,
          onChanged: (value) => setState(() => _reroutingAlerts = value),
        ),
        _sectionTitle(context, 'Data & storage'),
        Align(
          alignment: Alignment.centerLeft,
          child: SyncStatusIndicator(service: _syncService),
        ),
        const SizedBox(height: RoadSenseSpacing.sm),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Offline data'),
          subtitle: const Text(
            'Keep recent trip information available without a connection.',
          ),
          value: _offlineData,
          onChanged: (value) => setState(() => _offlineData = value),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Pending synchronization'),
          subtitle: const Text(
            'Allow locally buffered observations to sync when possible.',
          ),
          value: _pendingSync,
          onChanged: (value) => setState(() => _pendingSync = value),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.cleaning_services_outlined),
          title: const Text('Clear local cache'),
          subtitle: Text(
            _cacheMessage.isEmpty
                ? 'Remove buffered local data from this device.'
                : _cacheMessage,
          ),
          onTap: () async {
            await _trackingService.clearQueue();
            if (mounted) {
              setState(() => _cacheMessage = 'Local cache cleared');
            }
          },
        ),
        _sectionTitle(context, 'About'),
        const ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('RoadSense'),
          subtitle: Text(
            'A research project for understanding road conditions.',
          ),
          trailing: Text('v1.0.0'),
        ),
      ],
    ),
  );

  Widget _sectionTitle(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(
      top: RoadSenseSpacing.lg,
      bottom: RoadSenseSpacing.sm,
    ),
    child: Text(title, style: Theme.of(context).textTheme.titleLarge),
  );
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.permission,
    required this.service,
    required this.title,
    required this.onRequest,
  });
  final PermissionType permission;
  final PermissionService service;
  final String title;
  final Future<void> Function(PermissionType) onRequest;

  @override
  Widget build(BuildContext context) => FutureBuilder<PermissionState>(
    future: service.status(permission),
    builder: (context, snapshot) {
      final state = snapshot.data ?? PermissionState.notRequested;
      final canRequest =
          state == PermissionState.notRequested ||
          state == PermissionState.denied;
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.shield_outlined),
        title: Text(title),
        subtitle: Text(permissionStateLabel(state)),
        trailing: canRequest
            ? TextButton(
                onPressed: () => onRequest(permission),
                child: const Text('Allow'),
              )
            : null,
      );
    },
  );
}
