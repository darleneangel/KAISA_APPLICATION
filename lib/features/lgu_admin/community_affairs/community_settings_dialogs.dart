import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'community_settings_service.dart';

const _forest = Color(0xFF00492C);
const _deepForest = Color(0xFF00301B);
const _ink = Color(0xFF151C27);
const _muted = Color(0xFF404942);
const _panelBg = Color(0xFFF3F6FC);
const _stroke = Color(0xFFC0C9C0);

Future<String?> showEditCommunityProfileDialog(
  BuildContext context, {
  required String currentName,
}) async {
  final controller = TextEditingController(text: currentName);
  String? errorText;

  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<String>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setModalState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text(
          'Edit Profile',
          style: TextStyle(
            fontFamily: 'Outfit',
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Update your self-entered administrator display name. '
                'Official staff identity and role assignments remain managed by the LGU Admin Directory.',
                style: TextStyle(fontSize: 13, color: _muted, height: 1.45),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                autofocus: true,
                maxLength: 80,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) {
                  if (errorText != null) setModalState(() => errorText = null);
                },
                decoration: InputDecoration(
                  labelText: 'Display name',
                  errorText: errorText,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _forest),
            onPressed: () {
              final trimmed = controller.text.trim();
              if (trimmed.length < 2 || trimmed.length > 80) {
                setModalState(() {
                  errorText = 'Enter between 2 and 80 characters.';
                });
                return;
              }
              Navigator.pop(dialogContext, trimmed);
            },
            child: const Text('Save changes'),
          ),
        ],
      ),
    ),
  );
  try {
    final result = await navigator.push(route);
    await route.completed;
    return result;
  } finally {
    controller.dispose();
  }
}

Future<bool> showTwoFactorAuthDialog(
  BuildContext context, {
  required CommunitySettingsService service,
  required CommunityAdminSettingsOverview overview,
}) async {
  var changed = false;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => _TwoFactorDialogBody(
      service: service,
      overview: overview,
      onChanged: () => changed = true,
    ),
  );
  return changed;
}

class _TwoFactorDialogBody extends StatefulWidget {
  const _TwoFactorDialogBody({
    required this.service,
    required this.overview,
    required this.onChanged,
  });

  final CommunitySettingsService service;
  final CommunityAdminSettingsOverview overview;
  final VoidCallback onChanged;

  @override
  State<_TwoFactorDialogBody> createState() => _TwoFactorDialogBodyState();
}

class _TwoFactorDialogBodyState extends State<_TwoFactorDialogBody> {
  final _codeController = TextEditingController();
  AuthMFAEnrollResponse? _pendingEnrollment;
  bool _busy = false;
  String? _error;
  late List<CommunityMfaFactor> _factors;

  @override
  void initState() {
    super.initState();
    _factors = List.of(widget.overview.mfaFactors);
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _startEnrollment() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await widget.service.enrollTotp();
      if (!mounted) return;
      setState(() => _pendingEnrollment = response);
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Unable to start authenticator setup.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyEnrollment() async {
    final pending = _pendingEnrollment;
    final code = _codeController.text.trim();
    if (pending == null) return;
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(
        () => _error = 'Enter the 6-digit code from your authenticator app.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.verifyTotp(factorId: pending.id, code: code);
      widget.onChanged();
      if (mounted) Navigator.pop(context);
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Verification failed. Check the 6-digit code.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeFactor(CommunityMfaFactor factor) async {
    final codeInput = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (confirmContext) => AlertDialog(
        title: const Text('Disable authenticator factor?'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Enter your current 6-digit authenticator code if your session requires re-verification, then confirm removal.',
                style: TextStyle(fontSize: 13, color: _muted),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: codeInput,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(
                  labelText: '6-digit code (required if AAL1)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(confirmContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFBA1A1A),
            ),
            onPressed: () => Navigator.pop(confirmContext, true),
            child: const Text('Remove factor'),
          ),
        ],
      ),
    );
    final code = codeInput.text.trim();
    codeInput.dispose();
    if (confirm != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.unenrollFactor(
        factorId: factor.id,
        verificationCode: code.isEmpty ? null : code,
      );
      widget.onChanged();
      if (!mounted) return;
      setState(() {
        _factors = _factors.where((f) => f.id != factor.id).toList();
      });
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not remove MFA factor.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pendingEnrollment;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: const Text(
        'Two-Factor Authentication',
        style: TextStyle(
          fontFamily: 'Outfit',
          fontWeight: FontWeight.w700,
          color: _ink,
        ),
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Protect your Community Affairs administrator account with a time-based one-time password (TOTP) authenticator app.',
                style: TextStyle(fontSize: 13, color: _muted, height: 1.45),
              ),
              const SizedBox(height: 16),
              if (_error != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFDAD6),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      color: Color(0xFF93000A),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              if (pending != null) ...[
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: _stroke),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: QrImageView(
                      data: pending.totp?.uri ?? '',
                      size: 168,
                      backgroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if ((pending.totp?.secret ?? '').isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: _panelBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            'Secret: ${pending.totp!.secret}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _ink,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy secret key',
                          icon: const Icon(Icons.copy_outlined, size: 17),
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: pending.totp!.secret),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                TextField(
                  controller: _codeController,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: 'Enter 6-digit verification code',
                    border: OutlineInputBorder(),
                  ),
                ),
              ] else if (_factors.isNotEmpty) ...[
                for (final factor in _factors)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _panelBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _stroke.withValues(alpha: 0.7)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.phonelink_lock_outlined,
                          color: _forest,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                factor.friendlyName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: _ink,
                                ),
                              ),
                              Text(
                                'Added ${formatPhtTimestamp(factor.createdAt)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: _muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: _busy ? null : () => _removeFactor(factor),
                          child: const Text(
                            'Remove',
                            style: TextStyle(color: Color(0xFFBA1A1A)),
                          ),
                        ),
                      ],
                    ),
                  ),
              ] else ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _panelBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.info_outline, color: _forest, size: 20),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'No authenticator app is currently enrolled on this account.',
                          style: TextStyle(fontSize: 13, color: _muted),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (pending != null)
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _forest),
            onPressed: _busy ? null : _verifyEnrollment,
            child: Text(_busy ? 'Verifying...' : 'Verify & Enable'),
          )
        else
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: _forest),
            onPressed: _busy ? null : _startEnrollment,
            icon: const Icon(Icons.qr_code_2_rounded, size: 18),
            label: Text(_busy ? 'Starting...' : 'Set up Authenticator'),
          ),
      ],
    );
  }
}

Future<bool> showActiveSessionsDialog(
  BuildContext context, {
  required CommunitySettingsService service,
  required CommunityAdminSettingsOverview overview,
}) async {
  var changed = false;
  var busy = false;
  String? error;

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setModalState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text(
          'Active Sessions',
          style: TextStyle(
            fontFamily: 'Outfit',
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
        ),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${overview.activeSessionsCount} active session'
                  '${overview.activeSessionsCount == 1 ? '' : 's'} '
                  'recorded in Supabase Auth for your administrator account.',
                  style: const TextStyle(fontSize: 13, color: _muted),
                ),
                const SizedBox(height: 14),
                if (error != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFDAD6),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      error!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF93000A),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (overview.sessions.isEmpty)
                  const Text(
                    'Current session details are unavailable.',
                    style: TextStyle(fontSize: 13, color: _muted),
                  )
                else
                  for (var i = 0; i < overview.sessions.length; i++)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _panelBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _stroke.withValues(alpha: 0.7),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.desktop_windows_outlined,
                            color: _forest,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        overview.sessions[i].deviceLabel,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: _ink,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                    if (i == 0)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: _forest.withValues(alpha: 0.1),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: const Text(
                                          'Latest',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: _forest,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  [
                                    if ((overview.sessions[i].ip ?? '')
                                        .isNotEmpty)
                                      'IP ${overview.sessions[i].ip}',
                                    'Active ${formatPhtTimestamp(overview.sessions[i].updatedAt ?? overview.sessions[i].createdAt)}',
                                    if ((overview.sessions[i].aal ?? '')
                                        .isNotEmpty)
                                      overview.sessions[i].aal!.toUpperCase(),
                                  ].join(' · '),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: _muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          if (overview.activeSessionsCount > 1)
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: _deepForest),
              onPressed: busy
                  ? null
                  : () async {
                      setModalState(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        await service.signOutOtherSessions();
                        changed = true;
                        if (dialogContext.mounted) {
                          Navigator.pop(dialogContext);
                        }
                      } on AuthException catch (e) {
                        setModalState(() {
                          busy = false;
                          error = e.message;
                        });
                      } catch (_) {
                        setModalState(() {
                          busy = false;
                          error = 'Unable to sign out other sessions.';
                        });
                      }
                    },
              icon: const Icon(Icons.logout_rounded, size: 17),
              label: Text(busy ? 'Signing out...' : 'Sign out other sessions'),
            ),
        ],
      ),
    ),
  );
  return changed;
}
