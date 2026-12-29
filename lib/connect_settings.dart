import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'package:flutter/services.dart';

class LifeHubSharingPage extends StatefulWidget {
  const LifeHubSharingPage({super.key});
  @override
  State<LifeHubSharingPage> createState() => _LifeHubSharingPageState();
}

class _LifeHubSharingPageState extends State<LifeHubSharingPage> {
  static const channel = MethodChannel('expensehub/lifehub_connect');
  Map<dynamic, dynamic>? _status;
  String _scope = 'personal';
  bool _busy = false;
  String? _message;

  @override
  void initState() { super.initState(); _refresh(); }

  Future<void> _refresh() async {
    try {
      final status = await channel.invokeMapMethod('status');
      if (mounted) setState(() {
        _status = status;
        _scope = (status?['scope'] as String?) ?? 'personal';
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'Automatic sync requires the Android companion apps.');
    }
  }

  Future<void> _configure() async {
    final cert = _status?['fingerprint'] as String?;
    if (cert == null || _busy) return;
    final approved = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Authorize LifeHub?'),
      content: SingleChildScrollView(child: Text(
        'Share $_scope financial summaries with the installed LifeHub app automatically. '
        'Import the LifeHub master project catalog and share wallet balances, project spending totals, budgets, savings and upcoming payments, '
        'but not receipts, notes or credentials. Verify you installed LifeHub from your trusted source.\n\n'
        'Installed signing fingerprint:\n$cert')),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Authorize'))],
    ));
    if (approved != true || !mounted) return;
    await _run('enable', {'scope': _scope, 'fingerprint': cert});
  }

  Future<void> _run(String method, [Map<String, String>? args]) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await channel.invokeMethod(method, args);
      await _refresh();
      if (mounted) setState(() => _message = method == 'enable'
        ? 'Sharing enabled. Open LifeHub and connect there too.'
        : 'Sharing revoked. Existing copies in LifeHub may remain.');
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not change the connection. Please retry.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final installed = _status?['fingerprint'] != null;
    final enabled = _status?['enabled'] == true;
    return Scaffold(appBar: AppBar(title: const Text('LifeHub Connect')), body: ListView(
      padding: const EdgeInsets.all(20), children: [
        Icon(enabled ? Icons.sync : Icons.link_off, size: 48),
        Text(enabled ? 'Automatic sharing enabled' : 'Not connected',
          style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        const Text('Only approved LifeHub installations can read this limited financial summary. LifeHub owns project identities; ExpenseHub remains the sole owner of financial records. Reauthorize in LifeHub to share its projects. No cloud or manual files are required.'),
        const SizedBox(height: 20),
        if (!installed) const ListTile(leading: Icon(Icons.info_outline),
          title: Text('Install the updated LifeHub app first')),
        IvyField(DropdownButtonFormField<String>(isExpanded:true,initialValue: _scope, decoration: const InputDecoration(labelText: 'Data scope'),
          items: const [DropdownMenuItem(value: 'personal', child: Text('Personal only')),
            DropdownMenuItem(value: 'work', child: Text('Work only')),
            DropdownMenuItem(value: 'all', child: Text('Personal and work'))],
          onChanged: _busy ? null : (v) { if (v != null) setState(() => _scope = v); })),
        const SizedBox(height: 12),
        FilledButton.icon(onPressed: installed && !_busy ? _configure : null, icon: const Icon(Icons.link),
          label: Text(enabled ? 'Update sharing permission' : 'Authorize LifeHub')),
        if (enabled) OutlinedButton(onPressed: _busy ? null : () => _run('disable'), child: const Text('Revoke access')),
        TextButton(onPressed: _busy ? null : _refresh, child: const Text('Refresh status')),
        if (_busy) const LinearProgressIndicator(),
        if (_message != null) Text(_message!),
        const SizedBox(height: 12),
        const Text('Reauthorization is required if the installed companion’s signing certificate changes. Revoking stops future reads; it does not remotely erase earlier copies.'),
      ]));
  }
}
