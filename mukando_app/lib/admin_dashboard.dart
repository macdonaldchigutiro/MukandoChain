import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'theme.dart';

/// Administrator overview and management of existing circle member slots.
class AdminDashboard extends StatelessWidget {
  final SavingsCircle data;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onApprove;

  const AdminDashboard({
    super.key,
    required this.data,
    required this.onRefresh,
    required this.onApprove,
  });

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
            const Text('Manage members',
              style: TextStyle(color: Palette.text, fontSize: 19,
                fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text('Edit display names and issue one-use account invitations. '
              'Membership size and payout order stay fixed for this round.',
              style: TextStyle(color: Palette.dim)),
            const SizedBox(height: 12),
            for (final member in data.members)
              Padding(padding: const EdgeInsets.only(bottom: 9),
                child: GlassCard(
                  child: Wrap(
                    spacing: 12, runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      SizedBox(width: 190,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(member.name, style: const TextStyle(
                              color: Palette.text, fontWeight: FontWeight.w600)),
                            Text(member.hasAccount ? 'Account active' : 'No account',
                              style: TextStyle(
                                color: member.hasAccount ? Palette.emerald : Palette.dim,
                                fontSize: 12)),
                          ])),
                      Text(member.paid ? 'Paid' : 'Awaiting payment',
                        style: TextStyle(
                          color: member.paid ? Palette.emerald : Palette.gold)),
                      OutlinedButton.icon(
                        onPressed: () => _rename(context, member),
                        icon: const Icon(Icons.edit, size: 17),
                        label: const Text('Edit')),
                      if (!member.hasAccount)
                        OutlinedButton.icon(
                          onPressed: () => _invite(context, member),
                          icon: const Icon(Icons.person_add, size: 17),
                          label: const Text('Invite')),
                    ],
                  ),
                )),
          ],
        ),
      );
    });
  }
}
