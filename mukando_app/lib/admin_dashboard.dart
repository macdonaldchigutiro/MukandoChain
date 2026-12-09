import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'theme.dart';

/// Administrator overview and management of existing circle member slots.
class AdminDashboard extends StatefulWidget {
  final SavingsCircle data;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onApprove;

  const AdminDashboard({
    super.key,
    required this.data,
    required this.onRefresh,
    required this.onApprove,
  });

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  String _search = '';
  String _filter = 'All';

  SavingsCircle get data => widget.data;
  Future<void> Function() get onRefresh => widget.onRefresh;
  Future<void> Function() get onApprove => widget.onApprove;

  List<Member> get _filteredMembers {
    return data.members.where((m) {
      final matchesSearch = m.name.toLowerCase().contains(_search.toLowerCase()) ||
          m.id.toLowerCase().contains(_search.toLowerCase());
      final matchesFilter = switch (_filter) {
        'Unpaid' => !m.paid,
        'No account' => !m.hasAccount,
        'Registered' => m.hasAccount,
        _ => true,
      };
      return matchesSearch && matchesFilter;
    }).toList();
  }

  void _memberDetails(BuildContext context, Member member) {
    final payments = data.ledger.where((b) =>
      b.type == 'CONTRIBUTION' && b.data['member_id'] == member.id).toList();
    final payouts = data.ledger.where((b) =>
      b.type == 'PAYOUT' && b.data['member_id'] == member.id).toList();
    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text(member.name),
      content: SizedBox(width: 460, child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Member ID: ${member.id}'),
          Text('Account: ${member.hasAccount ? "Registered" : "Not registered"}'),
          Text('Current cycle: ${member.paid ? "Paid" : "Awaiting payment"}'),
          Text('Total contributions recorded: ${money(member.totalPaid)}'),
          Text('Recorded payouts: ${payouts.length}'),
          const SizedBox(height: 16),
          const Text('Recent contribution history',
            style: TextStyle(fontWeight: FontWeight.bold)),
          for (final block in payments.take(8))
            ListTile(
              dense: true,
              title: Text('Cycle ${block.data['cycle']} • ${money((block.data['amount'] as num).toInt())}'),
              subtitle: Text(fmtDate(block.ts)),
            ),
          if (payments.isEmpty) const Text('No contributions recorded yet.'),
        ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx),
          child: const Text('Close')),
      ],
    ));
  }

  Future<void> _copyReport(BuildContext context) async {
    if (!data.integrity.valid) {
      _message(context, 'Ledger integrity failed. Export is blocked.');
      return;
    }
    String csv(String value) {
      final protected = RegExp(r'^[\\s]*[=+\\-@]').hasMatch(value)
          ? "'$value" : value;
      return '"${protected.replaceAll('"', '""')}"';
    }
    final rows = <String>[
      'Record,Date,Type,Cycle,Member,Amount,Recorded By,Approved By,Hash',
      for (final block in data.ledger.reversed)
        [
          block.index.toString(),
          DateTime.fromMillisecondsSinceEpoch((block.ts * 1000).round())
              .toIso8601String(),
          block.type,
          (block.data['cycle'] ?? '').toString(),
          csv((block.data['member_name'] ??
              block.data['new_name'] ?? '').toString()),
          (block.data['amount'] ?? '').toString(),
          csv((block.data['recorded_by'] ??
              block.data['requested_by'] ?? block.data['changed_by'] ?? '').toString()),
          csv((block.data['approved_by'] ?? '').toString()),
          block.hash,
        ].join(','),
    ];
    await Clipboard.setData(ClipboardData(text: rows.join('\n')));
    if (context.mounted) {
      _message(context, 'Ledger report copied as CSV. Paste into Excel to save it.');
    }
  }

  Future<void> _rename(BuildContext context, Member member) async {
    final controller = TextEditingController(text: member.name);
    try {
      final newName = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Edit ${member.name}'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Display name'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: const Text('Save')),
          ],
        ),
      );
      if (newName == null || newName == member.name) return;
      await Api.renameMember(member.id, newName);
      await onRefresh();
    } on ApiError catch (error) {
      if (context.mounted) _message(context, error.message);
    } catch (_) {
      if (context.mounted) _message(context, 'Could not update member');
    } finally {
      controller.dispose();
    }
  }

  Future<void> _invite(BuildContext context, Member member) async {
    try {
      final result = await Api.inviteMember(member.id);
      if (!context.mounted) return;
      final token = result['token'] as String;
      final expiry = DateTime.fromMillisecondsSinceEpoch(
          (result['expires_at'] as num).toInt() * 1000);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Invite ${member.name}'),
          content: SizedBox(
            width: 450,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Share this single-use token privately with the member. '
                'It is shown only now and expires after 48 hours.'),
              const SizedBox(height: 12),
              SelectableText(token,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
              const SizedBox(height: 12),
              Text('Expires: ${expiry.toLocal()}'),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: token));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Copy token')),
            FilledButton(onPressed: () => Navigator.pop(ctx),
              child: const Text('Done')),
          ],
        ),
      );
    } on ApiError catch (error) {
      if (context.mounted) _message(context, error.message);
    } catch (_) {
      if (context.mounted) _message(context, 'Could not create invitation');
    }
  }

  void _message(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)));
  }

  Widget _metric(String label, String value, IconData icon, Color color) {
    return GlassCard(
      child: Row(children: [
        Icon(icon, color: color, size: 30),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value, style: const TextStyle(
              color: Palette.text, fontSize: 23, fontWeight: FontWeight.w700)),
            Text(label, style: const TextStyle(
              color: Palette.dim, fontSize: 12)),
          ])),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = data.payoutRequest?.status == 'pending';
    final waiting = data.members.where((m) => !m.paid).toList();
    final registered = data.members.where((m) => m.hasAccount).length;
    return LayoutBuilder(builder: (context, size) {
      final wide = size.maxWidth > 960;
      return RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const Text('Administrator overview',
              style: TextStyle(color: Palette.text,
                fontSize: 23, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('Cycle ${data.cycle} • ${data.groupName}',
              style: const TextStyle(color: Palette.dim)),
            const SizedBox(height: 16),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: wide ? 4 : (size.maxWidth > 570 ? 2 : 1),
              childAspectRatio: wide ? 3.1 : (size.maxWidth > 570 ? 2.9 : 5),
              crossAxisSpacing: 12, mainAxisSpacing: 12,
              children: [
                _metric('Collected this cycle', money(data.pot),
                  Icons.account_balance_wallet, Palette.emerald),
                _metric('Contributions received',
                  '${data.paidCount} / ${data.members.length}',
                  Icons.how_to_reg, Palette.cyan),
                _metric('Pending contributions', '${waiting.length}',
                  Icons.pending_actions, Palette.gold),
                _metric('Active member accounts',
                  '$registered / ${data.members.length}',
                  Icons.verified_user, Palette.emerald),
              ],
            ),
            const SizedBox(height: 20),
            if (pending)
              GlassCard(borderColor: Palette.gold, child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Payout awaiting approval',
                    style: TextStyle(color: Palette.gold,
                      fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text('${data.recipientName} • ${money(data.payoutRequest!.amount)}',
                    style: const TextStyle(color: Palette.text)),
                  Text('Requested by ${data.payoutRequest!.requestedBy}',
                    style: const TextStyle(color: Palette.dim)),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: onApprove,
                    icon: const Icon(Icons.verified),
                    label: const Text('Review and approve')),
                ],
              ))
            else
              GlassCard(child: Text(data.canPayout
                ? 'All contributions received. Awaiting a Treasurer payout request.'
                : 'No payout awaiting approval.',
                style: const TextStyle(color: Palette.dim))),
            const SizedBox(height: 20),
            const SizedBox(height: 20),
            Row(children: [
              const Expanded(child: Text('Financial activity',
                style: TextStyle(color: Palette.text, fontSize: 19,
                  fontWeight: FontWeight.w700))),
              OutlinedButton.icon(
                onPressed: () => _copyReport(context),
                icon: const Icon(Icons.table_view, size: 18),
                label: const Text('Copy CSV')),
            ]),
            const SizedBox(height: 8),
            GlassCard(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Recorded payouts: ${data.ledger.where((b) => b.type == 'PAYOUT').length}',
                  style: const TextStyle(color: Palette.text)),
                const SizedBox(height: 8),
                for (final payout in data.ledger.where((b) => b.type == 'PAYOUT').take(4))
                  Padding(padding: const EdgeInsets.only(bottom: 7),
                    child: Row(children: [
                      const Icon(Icons.payments_outlined, color: Palette.gold, size: 17),
                      const SizedBox(width: 9),
                      Expanded(child: Text(
                        '${payout.data['member_name']} • Cycle ${payout.data['cycle']}',
                        style: const TextStyle(color: Palette.text))),
                      Text(money((payout.data['amount'] as num).toInt()),
                        style: const TextStyle(color: Palette.gold)),
                    ])),
                if (data.ledger.every((b) => b.type != 'PAYOUT'))
                  const Text('No payouts recorded yet.',
                    style: TextStyle(color: Palette.dim)),
                const SizedBox(height: 8),
                const Text('This is a ledger report, not evidence of a bank transfer.',
                  style: TextStyle(color: Palette.dim, fontSize: 12)),
              ],
            )),
            const SizedBox(height: 20),
            const Text('Manage members',
              style: TextStyle(color: Palette.text, fontSize: 19,
                fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text('Search, filter, edit and invite existing members. '
              'Payout order is fixed for the current round.',
              style: TextStyle(color: Palette.dim)),
            const SizedBox(height: 12),
            Wrap(spacing: 12, runSpacing: 8, children: [
              SizedBox(width: wide ? 330 : 230, child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search members',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (value) => setState(() => _search = value.trim()),
              )),
              DropdownButton<String>(
                value: _filter,
                items: const ['All', 'Unpaid', 'No account', 'Registered']
                  .map((filter) => DropdownMenuItem(
                    value: filter, child: Text(filter))).toList(),
                onChanged: (value) => setState(() => _filter = value ?? 'All'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('${_filteredMembers.length} of ${data.members.length} shown',
                  style: const TextStyle(color: Palette.dim)),
              ),
            ]),
            const SizedBox(height: 8),
            for (final member in _filteredMembers)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: GlassCard(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: Palette.node,
                      child: Text(member.initial,
                        style: const TextStyle(color: Palette.emerald)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(member.name, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Palette.text,
                            fontWeight: FontWeight.w600)),
                        Text(
                          '${member.paid ? "Paid" : "Unpaid"} • '
                          '${member.hasAccount ? "Registered" : "No account"}',
                          style: TextStyle(
                            color: member.paid ? Palette.emerald : Palette.gold,
                            fontSize: 12)),
                      ],
                    )),
                    IconButton(
                      tooltip: 'View member history',
                      onPressed: () => _memberDetails(context, member),
                      icon: const Icon(Icons.history, color: Palette.cyan)),
                    IconButton(
                      tooltip: 'Edit member name',
                      onPressed: () => _rename(context, member),
                      icon: const Icon(Icons.edit_outlined, color: Palette.emerald)),
                    if (!member.hasAccount)
                      IconButton(
                        tooltip: 'Invite member',
                        onPressed: () => _invite(context, member),
                        icon: const Icon(Icons.person_add_alt, color: Palette.emerald)),
                  ]),
                ),
              ),
            if (_filteredMembers.isEmpty)
              const Padding(padding: EdgeInsets.all(20),
                child: Text('No members match your search or filter.',
                  style: TextStyle(color: Palette.dim))),

          ],
        ),
      );
    });
  }
}
