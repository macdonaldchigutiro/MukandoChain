import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'admin_dashboard.dart';
import 'celebration.dart';
import 'circle_view.dart';
import 'ledger_screen.dart';
import 'member_sheet.dart';
import 'members_screen.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Palette.bg,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const MukandoChainApp());
}

class MukandoChainApp extends StatelessWidget {
  const MukandoChainApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MukandoChain',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: Palette.bg,
        colorScheme: const ColorScheme.dark(
          primary: Palette.emerald,
          secondary: Palette.cyan,
        ),
        useMaterial3: true,
      ),
      home: const Shell(),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  SavingsCircle? _d;
  bool _offline = false;
  Timer? _timer;
  int _tab = 0;
  String? _selectedId;
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _loggingIn = false;
  String? _loginError;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!Api.isLoggedIn) return;
    try {
      final d = await Api.fetch();
      if (!mounted) return;
      setState(() {
        _d = d;
        _offline = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _offline = true);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(message),
      ));
  }

  Future<bool> _call(String path, {String? ok}) async {
    try {
      await Api.post(path);
      HapticFeedback.mediumImpact();
      if (ok != null) _snack(ok);
      await _refresh();
      return true;
    } on ApiError catch (e) {
      _snack(e.message);
      return false;
    } catch (_) {
      _snack("Couldn't reach the server.");
      return false;
    }
  }

  void _openMember(Member m) {
    final d = _d;
    if (d == null) return;

    HapticFeedback.selectionClick();
    setState(() => _selectedId = m.id);
    showMemberSheet(
      context: context,
      member: m,
      circle: d,
      onRecord: d.account.role == 'member' ? null : () => _call(
        '/api/members/${m.id}/contribute',
        ok: "${m.name}'s ${money(d.contribution)} payment recorded",
      ),
    ).then((_) {
      if (mounted) setState(() => _selectedId = null);
    });
  }

  Future<void> _payout(SavingsCircle d) async {
    final role = d.account.role;
    final request = d.payoutRequest;
    final approve = role == 'admin' && request?.status == 'pending';
    if (!approve && role != 'treasurer') {
      _snack('A Treasurer must request the payout before an Administrator approves it.');
      return;
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0A1820),
        title: Text(approve ? 'Approve payout?' : 'Request payout?'),
        content: Text(
          '${d.recipientName} is due ${money(d.pot)}. '
          'The Treasurer requests and a different Administrator approves. '
          'Approval records the payout in the ledger; it does not transfer funds.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true),
            child: Text(approve ? 'Approve' : 'Request')),
        ],
      ),
    );
    if (go != true) return;
    if (approve) {
      if (await _call('/api/payout/approve', ok: 'Payout approved and recorded')) {
        if (!mounted) return;
        showCelebration(context, 'Payout recorded',
          '${d.recipientName} is the recipient for this cycle');
      }
    } else {
      await _call('/api/payout/request', ok: 'Payout request sent for approval');
    }
  }

  Future<void> _login() async {
    if (_loggingIn) return;
    setState(() { _loggingIn = true; _loginError = null; });
    try {
      await Api.login(_username.text.trim(), _password.text);
      _password.clear();
      if (!mounted) return;
      setState(() { _d = null; _offline = false; _tab = 0; });
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      setState(() => _loginError =
        e is ApiError ? e.message : 'Could not reach the backend');
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  Future<void> _claimInvitation() async {
    final tokenController = TextEditingController();
    final usernameController = TextEditingController();
    final passwordController = TextEditingController();
    try {
      final submitted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Join your savings circle'),
          content: SizedBox(width: 400,
            child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Ask your Administrator for a member invitation token.'),
                const SizedBox(height: 14),
                TextField(controller: tokenController,
                  decoration: const InputDecoration(labelText: 'Invitation token')),
                TextField(controller: usernameController,
                  decoration: const InputDecoration(labelText: 'Choose username')),
                TextField(controller: passwordController, obscureText: true,
                  decoration: const InputDecoration(labelText: 'Password (12+ characters)')),
              ],
            )),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create account')),
          ],
        ),
      );
      if (submitted != true) return;
      await Api.claimInvite(tokenController.text.trim(),
        usernameController.text.trim(), passwordController.text);
      if (!mounted) return;
      _snack('Account created. Sign in with your new credentials.');
    } on ApiError catch (error) {
      _snack(error.message);
    } catch (_) {
      _snack('Could not create account');
    } finally {
      tokenController.dispose();
      usernameController.dispose();
      passwordController.dispose();
    }
  }

  Future<void> _accountSettings() async {
    final current = TextEditingController();
    final next = TextEditingController();
    final confirm = TextEditingController();
    try {
      final submit = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Change your password'),
          content: SizedBox(width: 400, child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: current, obscureText: true,
                decoration: const InputDecoration(labelText: 'Current password')),
              TextField(controller: next, obscureText: true,
                decoration: const InputDecoration(labelText: 'New password (12+ characters)')),
              TextField(controller: confirm, obscureText: true,
                decoration: const InputDecoration(labelText: 'Confirm new password')),
            ]),
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Change password')),
          ],
        ),
      );
      if (submit != true) return;
      if (next.text.length < 12 || next.text != confirm.text) {
        _snack('Use 12+ characters and matching passwords.');
        return;
      }
      await Api.changePassword(current.text, next.text);
      if (!mounted) return;
      setState(() { _d = null; _tab = 0; _loginError = null; });
      _snack('Password changed. Sign in again.');
    } on ApiError catch (error) {
      _snack(error.message);
    } catch (_) {
      _snack('Could not change password');
    } finally {
      current.dispose();
      next.dispose();
      confirm.dispose();
    }
  }

  Widget _loginPage() {
    return Scaffold(
      body: AppBackground(
        child: SafeArea(child: Center(child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.lock_outline, color: Palette.emerald, size: 48),
                const SizedBox(height: 20),
                const Text('MUKANDOCHAIN',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Palette.text,
                    fontSize: 25, fontWeight: FontWeight.bold, letterSpacing: 3)),
                const SizedBox(height: 8),
                const Text('Sign in to your savings circle',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Palette.dim)),
                const SizedBox(height: 28),
                TextField(controller: _username,
                  decoration: const InputDecoration(labelText: 'Username',
                    border: OutlineInputBorder()),
                  textInputAction: TextInputAction.next),
                const SizedBox(height: 12),
                TextField(controller: _password, obscureText: true,
                  onSubmitted: (_) => _login(),
                  decoration: const InputDecoration(labelText: 'Password',
                    border: OutlineInputBorder())),
                if (_loginError != null) ...[
                  const SizedBox(height: 12),
                  Text(_loginError!, style: const TextStyle(color: Palette.red)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _loggingIn ? null : _login,
                  child: Padding(padding: const EdgeInsets.all(12),
                    child: Text(_loggingIn ? 'Signing in…' : 'Sign in')),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  icon: const Icon(Icons.person_add),
                  label: const Text('Join using invitation'),
                  onPressed: _claimInvitation,
                ),
                TextButton.icon(
                  icon: const Icon(Icons.help_outline, size: 18),
                  label: const Text('Create account or reset password'),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Account access'),
                      content: const Text(
                        'MukandoChain is a local prototype. New accounts must '
                        'be created by the circle operator on the backend computer. '
                        'If you forgot your password, ask the operator to run '
                        'python reset_password.py YOUR_USERNAME in the '
                        'mukando_backend folder. No email recovery is configured yet.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('OK'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Local prototype • No real-money transfers',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Palette.dim, fontSize: 12)),
              ],
            ),
          ),
        ))),
      ),
    );
  }

  void _howItWorks() {
    Widget point(IconData icon, String title, String body) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: Palette.emerald),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            color: Palette.text, fontWeight: FontWeight.w700)),
                    Text(body,
                        style: const TextStyle(
                            color: Palette.dim, fontSize: 13, height: 1.35)),
                  ],
                ),
              ),
            ],
          ),
        );

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
        decoration: const BoxDecoration(
          color: Color(0xFF0A1820),
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          border: Border(top: BorderSide(color: Palette.glassBorder)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('HOW IT WORKS',
                style: TextStyle(
                    color: Palette.cyan, letterSpacing: 3, fontSize: 12)),
            const SizedBox(height: 16),
            point(Icons.touch_app, 'Tap a member to record a payment',
                'Every member pays the same amount each cycle. One member receives the whole pot, in turn.'),
            point(Icons.link, 'Every record is linked to the one before',
                'Like links in a chain. Change an old record and the chain breaks.'),
            point(Icons.verified_user, 'Every signed-in member can check',
                'Open the Ledger tab and tap Verify now. All members see the same records.'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!Api.isLoggedIn) return _loginPage();
    final d = _d;
    return Scaffold(
      body: AppBackground(
        child: SafeArea(
          child: Column(
            children: [
              _header(),
              if (_offline)
                Container(
                  width: double.infinity,
                  color: const Color(0x33FF4D6D),
                  padding: const EdgeInsets.all(6),
                  child: const Text('Offline: trying to reconnect…',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Palette.red, fontSize: 12)),
                ),
              Expanded(
                child: d == null
                    ? const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(color: Palette.emerald),
                            SizedBox(height: 14),
                            Text('Opening your circle…',
                                style: TextStyle(color: Palette.dim)),
                          ],
                        ),
                      )
                    : IndexedStack(
                        index: _tab,
                        children: [
                          _circlePage(d),
                          LedgerScreen(data: d, onRefresh: _refresh),
                          MembersScreen(
                              data: d, onTap: _openMember, onRefresh: _refresh),
                          if (d.account.role == 'admin')
                            AdminDashboard(
                              data: d,
                              onRefresh: _refresh,
                              onApprove: () => _payout(d),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF08131A),
        indicatorColor: Palette.emerald.withOpacity(0.18),
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          const NavigationDestination(
              icon: Icon(Icons.blur_circular), label: 'Circle'),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: d != null && !d.integrity.valid,
              label: const Text('!'),
              child: const Icon(Icons.link),
            ),
            label: 'Ledger',
          ),
          const NavigationDestination(
              icon: Icon(Icons.groups), label: 'Members'),
          if (d?.account.role == 'admin')
            const NavigationDestination(
              icon: Icon(Icons.dashboard_customize), label: 'Admin'),
        ],
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 4, 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShaderMask(
                  shaderCallback: (r) => emeraldGradient.createShader(r),
                  child: const Text('MUKANDOCHAIN',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 4,
                        color: Colors.white,
                      )),
                ),
                Text(((_d?.account.role ?? 'signed in') + ' • ' + (_d?.groupName ?? 'SAVINGS CIRCLE')).toUpperCase(),
                    style: const TextStyle(
                        color: Palette.dim, fontSize: 10, letterSpacing: 3)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'How it works',
            onPressed: _howItWorks,
            icon: const Icon(Icons.help_outline, color: Palette.dim),
          ),
          if (_d?.account.role == 'admin') PopupMenuButton<String>(
            icon: const Icon(Icons.science_outlined, color: Palette.cyan),
            tooltip: 'Demo controls',
            color: const Color(0xFF0E2530),
            onSelected: (v) async {
              switch (v) {
                case 'fill':
                  await _call('/api/demo/fill', ok: 'Everyone has paid');
                  break;
                case 'tamper':
                  if (await _call('/api/demo/tamper',
                      ok: 'A record was secretly changed')) {
                    if (mounted) setState(() => _tab = 1);
                  }
                  break;
                default:
                  await _call('/api/demo/reset', ok: 'Demo reset');
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'fill', child: Text('Everyone pays')),
              PopupMenuItem(
                  value: 'tamper', child: Text('Tamper with a record')),
              PopupMenuItem(value: 'reset', child: Text('Reset demo')),
            ],
          ),
          IconButton(
            tooltip: 'Account settings',
            icon: const Icon(Icons.manage_accounts_outlined, color: Palette.dim),
            onPressed: _accountSettings,
          ),
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout, color: Palette.dim),
            onPressed: () async {
              try {
                await Api.signOut();
              } catch (_) {
                Api.logout();
              }
              if (mounted) setState(() { _d = null; _loginError = null; });
            },
          ),
        ],
      ),
    );
  }

  Widget _statusChip(String text, IconData icon, Color color,
      {VoidCallback? onTap}) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
          decoration: BoxDecoration(
            color: color.withOpacity(0.12),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withOpacity(0.45)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(text,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: color,
                        fontSize: 12,
                        fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _legendDot(Color c, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(shape: BoxShape.circle, color: c)),
          const SizedBox(width: 5),
          Text(label,
              style: const TextStyle(color: Palette.dim, fontSize: 11)),
        ],
      );

  Widget _circlePage(SavingsCircle d) {
    final ok = d.integrity.valid;
    Widget bottom;
    if (d.roundComplete) {
      bottom = const GlassCard(
        child: Row(
          children: [
            Icon(Icons.emoji_events, color: Palette.gold),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'Round complete. Everyone has received their payout.',
                style: TextStyle(color: Palette.text),
              ),
            ),
          ],
        ),
      );
    } else if (d.canPayout && (d.account.role == 'treasurer' || d.account.role == 'admin')) {
      bottom = GlowButton(
        label: d.account.role == 'treasurer'
          ? (d.payoutRequest == null ? 'REQUEST PAYOUT APPROVAL' : 'AWAITING ADMIN APPROVAL')
          : (d.payoutRequest?.status == 'pending' ? 'APPROVE PAYOUT' : 'AWAITING TREASURER REQUEST'),
        icon: Icons.payments_rounded,
        gradient: goldGradient,
        glow: Palette.gold,
        onTap: (d.account.role == 'treasurer' && d.payoutRequest == null) ||
          (d.account.role == 'admin' && d.payoutRequest?.status == 'pending')
          ? () => _payout(d) : null,
      );
    } else {
      bottom = Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.touch_app, color: Palette.dim, size: 18),
          const SizedBox(width: 8),
          Text(
            d.account.role == 'member'
              ? 'View member payments and ledger history'
              : 'Tap a member to record their ${money(d.contribution)} payment',
            style: const TextStyle(color: Palette.dim, fontSize: 13),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        children: [
          Row(
            children: [
              _statusChip(
                ok ? 'Ledger verified' : 'Tampering detected',
                ok ? Icons.verified_user : Icons.gpp_bad,
                ok ? Palette.emerald : Palette.red,
                onTap: () => setState(() => _tab = 1),
              ),
              const SizedBox(width: 8),
              _statusChip(
                d.roundComplete
                    ? 'Round complete'
                    : 'Cycle ${d.cycle} of ${d.members.length}',
                Icons.autorenew,
                Palette.cyan,
              ),
            ],
          ),
          Expanded(
            child: CircleView(
              data: d,
              selectedId: _selectedId,
              onTap: _openMember,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _legendDot(Palette.emerald, 'Paid'),
              const SizedBox(width: 16),
              _legendDot(Palette.pending, 'Pending'),
              const SizedBox(width: 16),
              _legendDot(Palette.gold, 'Receives pot'),
            ],
          ),
          const SizedBox(height: 14),
          bottom,
        ],
      ),
    );
  }
}
