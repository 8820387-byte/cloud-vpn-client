import 'package:fl_clash/common/site_routes.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';

class SiteRoutesPage extends StatefulWidget {
  const SiteRoutesPage({super.key});

  @override
  State<SiteRoutesPage> createState() => _SiteRoutesPageState();
}

class _SiteRoutesPageState extends State<SiteRoutesPage> {
  final input = TextEditingController();
  SiteRoutes? routes;
  bool saving = false;
  String? error;

  @override
  void initState() {
    super.initState();
    SiteRoutes.load().then((value) {
      if (mounted) setState(() => routes = value);
    });
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> change(SiteRoute? route, [String? remove]) async {
    final host = remove ?? normalizeDomain(input.text);
    if (host == null) {
      setState(() => error = '请填写有效域名，例如 example.com，不含协议或路径');
      return;
    }
    final next = SiteRoutes();
    next.entries.addAll(routes!.entries);
    if (route == null) {
      next.entries.remove(host);
    } else {
      next.entries[host] = route;
    }
    setState(() {
      saving = true;
      error = null;
    });
    var saved = false;
    try {
      saved = await next.save();
      if (!saved) throw StateError('save');
      routes = next;
      if (mounted && remove == null) input.clear();
      await globalState.appController.reloadSiteRoutes();
    } catch (_) {
      error = saved ? '已保存到本机，配置加载失败，请刷新订阅后重试' : '无法保存，请重试';
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final disabled = routes == null || saving;
    return Scaffold(
      appBar: AppBar(title: const Text('网站分流微调')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('仅在极速模式下对新连接生效，包含子域名。更具体的域名优先。强制直连会绕过代理，请谨慎选择。'),
        const SizedBox(height: 16),
        TextField(
            controller: input,
            enabled: !disabled,
            autocorrect: false,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
                labelText: '网站域名',
                hintText: 'example.com',
                errorText: error,
                errorMaxLines: 3,
                border: const OutlineInputBorder())),
        const SizedBox(height: 12),
        Wrap(spacing: 12, children: [
          FilledButton(
              onPressed: disabled ? null : () => change(SiteRoute.proxy),
              child: const Text('强制走代理')),
          OutlinedButton(
              onPressed: disabled ? null : () => change(SiteRoute.direct),
              child: const Text('强制直连')),
        ]),
        if (disabled) const LinearProgressIndicator(),
        const Divider(height: 32),
        if (routes != null)
          for (final entry in routes!.entries.entries)
            ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(entry.key),
                subtitle:
                    Text(entry.value == SiteRoute.proxy ? '强制走代理' : '强制直连'),
                onTap: disabled ? null : () => input.text = entry.key,
                trailing: IconButton(
                    tooltip: '删除规则',
                    icon: const Icon(Icons.delete_outline),
                    onPressed:
                        disabled ? null : () => change(null, entry.key))),
      ]),
    );
  }
}
