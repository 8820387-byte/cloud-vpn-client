import 'package:fl_clash/xboard/features/shared/widgets/cloud_connection.dart';
import 'package:fl_clash/xboard/features/shared/widgets/cloud_sheet.dart';
import 'package:fl_clash/xboard/features/shared/widgets/route_picker.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/proxies/proxies.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/xboard/features/latency/services/auto_latency_service.dart';
import 'package:fl_clash/l10n/l10n.dart';

class NodeSelectorBar extends ConsumerStatefulWidget {
  const NodeSelectorBar({super.key});
  @override
  ConsumerState<NodeSelectorBar> createState() => _NodeSelectorBarState();
}

class _NodeSelectorBarState extends ConsumerState<NodeSelectorBar> {
  String? _lastProxyName;
  bool _isFirstBuild = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      autoLatencyService.initialize(ref);
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) {
          autoLatencyService.testCurrentNode();
        }
      });
    });
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final groups = ref.watch(currentGroupsStateProvider).value;
    final selectedMap = ref.watch(selectedMapProvider);
    ref.listen(runTimeProvider, (previous, next) {
      final wasConnected = previous != null;
      final isConnected = next != null;
      if (wasConnected != isConnected) {
        autoLatencyService.onConnectionStatusChanged(isConnected);
      }
    });
    ref.listen(selectedMapProvider, (previous, next) {
      if (previous != null && next != previous) {
        Future.delayed(const Duration(milliseconds: 300), () {
          if (mounted) {
            autoLatencyService.onNodeChanged();
          }
        });
      }
    });
    if (groups.isEmpty) {
      return _buildEmptyState(context);
    }
    // The first visible group is the main route, even if AI or domestic
    // policies have independent saved preferences.
    final currentGroup = groups.first;
    if (currentGroup.all.isEmpty) return _buildEmptyState(context);
    final selected = currentGroup.getCurrentSelectedName(
      selectedMap[currentGroup.name] ?? '',
    );
    final currentProxy = currentGroup.all.firstWhere(
      (proxy) => proxy.name == selected,
      orElse: () => currentGroup.all.first,
    );
    _checkNodeChange(currentProxy);
    return CloudRouteTile(
        title: currentProxy.name,
        latency: _buildProxyLatency(currentProxy),
        onOpen: () => _pickRoute(context, currentGroup.name));
  }

  void _pickRoute(BuildContext context, String groupName) =>
      showCloudSheet<void>(
          context,
          (sheet) => RoutePicker(
              groupName: groupName,
              onMore: () {
                Navigator.pop(sheet);
                if (mounted) _openRoutes(context);
              }));

  void _openRoutes(BuildContext context) {
    final theme = Theme.of(context);
    Navigator.of(context).push(MaterialPageRoute(
        builder: (context) => Theme(
            data: theme,
            child: CommonScaffold(
                title: AppLocalizations.of(context).xboardProxy,
                body: const ProxiesView()))));
  }

  Widget _buildProxyLatency(Proxy proxy) {
    final delayState = ref.watch(getDelayProvider(
      proxyName: proxy.name,
      testUrl: ref.read(appSettingProvider).testUrl,
    ));
    return CloudRouteLatency(
      delay: delayState,
      onTest: () => _handleManualTest(proxy),
    );
  }

  Widget _buildEmptyState(BuildContext context) => CloudRouteTile(
      empty: true,
      title: AppLocalizations.of(context).xboardNoAvailableNodes,
      latency: Text(AppLocalizations.of(context).xboardClickToSetupNodes,
          style: Theme.of(context).textTheme.bodySmall),
      onOpen: () => _openRoutes(context));

  void _checkNodeChange(Proxy currentProxy) {
    if (_isFirstBuild) {
      _lastProxyName = currentProxy.name;
      _isFirstBuild = false;
      return;
    }
    if (_lastProxyName != currentProxy.name) {
      _lastProxyName = currentProxy.name;
      autoLatencyService.onNodeChanged();
    }
  }

  void _handleManualTest(Proxy proxy) {
    autoLatencyService.testProxy(proxy, forceTest: true);
  }
}
