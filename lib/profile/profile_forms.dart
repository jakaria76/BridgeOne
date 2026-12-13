import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import 'profile_api.dart';
import 'profile_photo.dart';

/// The pill button at the top right ("Save", "Edit").
class PillButton extends StatelessWidget {
  const PillButton({super.key, required this.label, required this.onPressed, this.busy = false});
  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: busy ? null : onPressed,
        style: TextButton.styleFrom(
          backgroundColor: AppColors.accent.withValues(alpha: 0.1),
          foregroundColor: AppColors.accentStrong,
          side: BorderSide(color: AppColors.accent.withValues(alpha: 0.18)),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          minimumSize: const Size(0, 40),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
        ),
        child: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(label),
      );
}

/// A page on the soft background with a top row: leading button, title and an action.
class _FormPage extends StatelessWidget {
  const _FormPage({required this.leading, required this.title, required this.children, this.action});
  final Widget leading;
  final String title;
  final Widget? action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SoftBackground(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              Container(
                color: Colors.white.withValues(alpha: 0.5),
                padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                child: Row(children: [
                  leading,
                  const SizedBox(width: 12),
                  Expanded(child: Text(title, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w500, color: AppColors.ink))),
                  ?action,
                ]),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 32 + MediaQuery.paddingOf(context).bottom),
                  children: children,
                ),
              ),
            ]),
          ),
        ),
      );
}

const _boxRadius = BorderRadius.all(Radius.circular(18));
final _boxColor = Colors.white.withValues(alpha: 0.75);

/// A label above a rounded white field.
class _Field extends StatelessWidget {
  const _Field({required this.label, required this.controller, this.fieldKey, this.enabled = true, this.obscure = false, this.keyboard, this.onChanged, this.onSubmitted, this.capitalization = TextCapitalization.none, this.action});
  final String label;
  final TextEditingController controller;
  final Key? fieldKey;
  final bool enabled;
  final bool obscure;
  final TextInputType? keyboard;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextCapitalization capitalization;
  final TextInputAction? action;

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(borderRadius: _boxRadius, borderSide: BorderSide(color: c, width: w));
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(left: 2, bottom: 8), child: Text(label, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500, color: AppColors.inkSoft))),
        TextField(
          key: fieldKey,
          controller: controller,
          enabled: enabled,
          obscureText: obscure,
          autocorrect: !obscure,
          enableSuggestions: !obscure,
          keyboardType: keyboard,
          textCapitalization: capitalization,
          textInputAction: action,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          style: const TextStyle(fontSize: 17, color: AppColors.ink),
          decoration: InputDecoration(

            filled: true,
            fillColor: _boxColor,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            border: border(Colors.white),
            enabledBorder: border(Colors.white),
            disabledBorder: border(Colors.white),
            focusedBorder: border(AppColors.accent, 1.6),
          ),
        ),
      ]),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(color: _boxColor, borderRadius: _boxRadius),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_rounded, size: 22, color: AppColors.inkSoft),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 15, height: 1.45, color: AppColors.inkSoft))),
        ]),
      );
}

void _toast(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? AppColors.danger : null));
}

// ── Change password ─────────────────────────────────────────────────────────

/// Change password: the current one, a new one that meets the rules, and it again. The
/// ERP website is signed out at once; other phones when they next open the app.
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key, required this.auth, required this.api});
  final AuthService auth;
  final ProfileApi api;

  /// From the sidebar: says so once the password is changed.
  static Future<void> open(BuildContext context, AuthService auth) async {
    final messenger = ScaffoldMessenger.of(context);
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ChangePasswordScreen(auth: auth, api: ProfileApi(auth.db, userId: auth.user!.id))));
    if (done == true) messenger.showSnackBar(const SnackBar(content: Text('Password changed. You stay signed in here; other devices are signed out.')));
  }

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _again = TextEditingController();
  bool _saving = false;
  bool _show = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _again.dispose();
    super.dispose();
  }

  List<(String, bool)> get _rules => ProfileApi.passwordRules(_current.text, _next.text);
  bool get _matches => _again.text.isNotEmpty && _again.text == _next.text;
  bool get _ready => _current.text.isNotEmpty && _rules.every((r) => r.$2) && _matches;

  Future<void> _save() async {
    if (!_ready || _saving) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final hash = await widget.api.changePassword(current: _current.text, next: _next.text);
      await widget.auth.passwordChanged(hash);
      if (mounted) Navigator.of(context).pop(true);
    } on ProfileException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    void changed(String _) => setState(() => _error = null);
    final mismatch = _again.text.isNotEmpty && !_matches;
    return _FormPage(
      leading: IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
      title: 'Change password',
      children: [
        const _Note('You will stay signed in on this device. Your other devices will be signed out.'),
        const SizedBox(height: 16),
        _Field(label: 'Current password', fieldKey: const ValueKey('pw-current'), controller: _current, enabled: !_saving, obscure: !_show, onChanged: changed, action: TextInputAction.next),
        _Field(label: 'New password', fieldKey: const ValueKey('pw-new'), controller: _next, enabled: !_saving, obscure: !_show, onChanged: changed, action: TextInputAction.next),
        Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.fromLTRB(18, 14, 16, 14),
          decoration: BoxDecoration(color: _boxColor, borderRadius: _boxRadius),
          child: Column(children: [
            for (final (text, ok) in _rules)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: ok
                        ? const Icon(Icons.check_circle_rounded, key: ValueKey(true), size: 20, color: AppColors.success)
                        : Container(key: const ValueKey(false), width: 20, height: 20, alignment: Alignment.center, child: Container(width: 15, height: 15, decoration: const BoxDecoration(color: AppColors.inkSoft, shape: BoxShape.circle))),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(text, style: TextStyle(fontSize: 15.5, color: ok ? AppColors.success : AppColors.inkSoft))),
                ]),
              ),
          ]),
        ),
        _Field(label: 'Confirm new password', fieldKey: const ValueKey('pw-again'), controller: _again, enabled: !_saving, obscure: !_show, onChanged: changed, onSubmitted: (_) => _save(), action: TextInputAction.done),
        if (mismatch) const Padding(padding: EdgeInsets.only(left: 4, bottom: 8), child: Text('The passwords do not match.', style: TextStyle(color: AppColors.danger))),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _show = !_show),
            icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded),
            label: Text(_show ? 'Hide passwords' : 'Show passwords'),
            style: TextButton.styleFrom(padding: EdgeInsets.zero, textStyle: const TextStyle(fontSize: 16)),
          ),
        ),
        if (_error != null) Padding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 0), child: Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 15))),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _ready && !_saving ? _save : null,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(56),
            shape: const RoundedRectangleBorder(borderRadius: _boxRadius),
            disabledBackgroundColor: const Color(0xFFE3E7EF),
            disabledForegroundColor: AppColors.inkMuted,
            textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
          ),
          child: _saving ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white)) : const Text('Update password'),
        ),
        const SizedBox(height: 18),
        const Text('Forgot your current password? Ask your administrator to reset it.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14.5, color: AppColors.inkSoft)),
      ],
    );
  }
}

// ── Edit profile ────────────────────────────────────────────────────────────

/// Edit profile: the photo, display name, mobile and email; what the administrator sets is
/// shown but not editable. Pops with the message to show once saved.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key, required this.auth, required this.api, required this.profile, this.pickPhoto = ProfilePhotos.pick, this.upload});
  final AuthService auth;
  final ProfileApi api;
  final Profile profile;
  final Future<Uint8List?> Function(ImageSource source) pickPhoto;

  /// Saves a chosen photo; by default to the ERP's Cloudinary.
  final Future<void> Function(Uint8List bytes)? upload;
  Future<void> uploadPhoto(Uint8List bytes) => (upload ?? (b) => ProfilePhotos.upload(auth.db, auth.user!.id, b))(bytes);

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final _name = TextEditingController(text: widget.profile.name);
  late final _phone = TextEditingController(text: widget.profile.phone);
  late final _email = TextEditingController(text: widget.profile.email ?? '');
  Uint8List? _photo;
  bool _removePhoto = false;
  bool _hasPhoto = false;
  bool _saving = false;
  String? _error;

  String get _userId => widget.auth.user!.id;

  @override
  void initState() {
    super.initState();
    ProfilePhotos.of(_userId).then((f) {
      if (mounted) setState(() => _hasPhoto = f != null);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  bool get _dirty =>
      _photo != null ||
      _removePhoto ||
      _name.text != widget.profile.name ||
      _phone.text != widget.profile.phone ||
      (widget.profile.linked && _email.text.trim() != (widget.profile.email ?? ''));

  Future<void> _pick(ImageSource source) async {
    try {
      final bytes = await widget.pickPhoto(source);
      if (bytes != null && mounted) {
        setState(() {
          _photo = bytes;
          _removePhoto = false;
        });
      }
    } on PhotoException catch (e) {
      if (mounted) _toast(context, e.message, error: true);
    }
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (!_dirty) return Navigator.of(context).pop();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final p = widget.profile;
      final detailsChanged = _name.text != p.name || _phone.text != p.phone || (p.linked && _email.text.trim() != (p.email ?? ''));
      if (detailsChanged) await widget.api.update(name: _name.text, phone: _phone.text, email: p.linked ? _email.text : null);
      if (_photo != null) await widget.uploadPhoto(_photo!);
      if (_removePhoto) await ProfilePhotos.remove(widget.auth.db, _userId);
      if (detailsChanged) await widget.auth.refreshUser();
      final newPhone = _phone.text.replaceAll(RegExp(r'[\s-]'), '');
      if (mounted) Navigator.of(context).pop(newPhone != p.phone ? 'Profile saved. Sign in with $newPhone from now on.' : 'Profile saved.');
    } on ProfileException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on PhotoException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not save the photo on this phone.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _close() async {
    if (_dirty && !_saving) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard changes?'),
          content: const Text('Your changes to the profile will not be saved.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep editing')),
            TextButton(onPressed: () => Navigator.pop(context, true), style: TextButton.styleFrom(foregroundColor: AppColors.danger), child: const Text('Discard')),
          ],
        ),
      );
      if (leave != true) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final user = widget.auth.user!;
    void changed(String _) => setState(() => _error = null);
    Widget photoButton(String label, IconData icon, ImageSource source) => OutlinedButton.icon(
          onPressed: _saving ? null : () => _pick(source),
          icon: Icon(icon, size: 22),
          label: Text(label),
          style: OutlinedButton.styleFrom(
            backgroundColor: _boxColor,
            foregroundColor: AppColors.accentStrong,
            side: const BorderSide(color: Colors.white),
            minimumSize: const Size(0, 54),
            padding: const EdgeInsets.symmetric(horizontal: 22),
            shape: const RoundedRectangleBorder(borderRadius: _boxRadius),
            textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
          ),
        );
    final fixed = <(String, String)>[
      ('Employee ID', p.employeeCode ?? '—'),
      ('Designation', p.designation ?? (p.isSR ? 'SR' : '—')),
      ('Role & permissions', p.isMaster ? 'Master account' : (p.roleName ?? '—')),
      ('Default branch', p.office ?? p.company ?? '—'),
      if (p.department != null) ('Department', p.department!),
    ];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: _FormPage(
        leading: IconButton(tooltip: 'Close', onPressed: _close, icon: const Icon(Icons.close_rounded, color: AppColors.ink)),
        title: 'Edit profile',
        action: PillButton(label: 'Save', onPressed: _save, busy: _saving),
        children: [
          Center(
            child: Stack(clipBehavior: Clip.none, children: [
              ProfileAvatar(
                userId: _removePhoto ? '' : user.id,
                initials: user.initials,
                preview: _photo,
                background: const LinearGradient(colors: [Color(0xFFE4E9FB), Color(0xFFD6DEFA)]),
                foreground: AppColors.accentStrong,
              ),
              Positioned(
                right: -2,
                bottom: -2,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(color: const Color(0xFF4F46E5), shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)),
                  child: const Icon(Icons.camera_rounded, size: 17, color: Colors.white),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          const Text('A square photo works best. Up to 1 MB — JPG or PNG.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: AppColors.inkSoft)),
          const SizedBox(height: 14),
          Wrap(alignment: WrapAlignment.center, spacing: 12, runSpacing: 10, children: [
            photoButton('Camera', Icons.camera_rounded, ImageSource.camera),
            photoButton('Gallery', Icons.image_rounded, ImageSource.gallery),
          ]),
          if ((_hasPhoto && !_removePhoto) || _photo != null)
            Center(
              child: TextButton(
                onPressed: _saving ? null : () => setState(() {
                  _photo = null;
                  _removePhoto = _hasPhoto;
                }),
                style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                child: const Text('Remove photo'),
              ),
            ),
          const SizedBox(height: 16),
          const _Section('EDITABLE'),
          _Field(label: 'Display name', fieldKey: const ValueKey('profile-name'), controller: _name, enabled: !_saving, onChanged: changed, capitalization: TextCapitalization.words, action: TextInputAction.next),
          _Field(label: 'Mobile', fieldKey: const ValueKey('profile-phone'), controller: _phone, enabled: !_saving, onChanged: changed, keyboard: TextInputType.phone, action: TextInputAction.next),
          if (p.linked)
            _Field(label: 'Email', fieldKey: const ValueKey('profile-email'), controller: _email, enabled: !_saving, onChanged: changed, keyboard: TextInputType.emailAddress, action: TextInputAction.done, onSubmitted: (_) => _save()),
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 6),
            child: Text('You sign in with your mobile number, so a new one is your new sign-in.', style: TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.fromLTRB(4, 6, 4, 0), child: Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 15))),
          const SizedBox(height: 14),
          const _Section('SET BY YOUR ADMINISTRATOR'),
          DecoratedBox(
            decoration: BoxDecoration(color: _boxColor, borderRadius: _boxRadius),
            child: Column(children: [
              for (final (i, (label, value)) in fixed.indexed) ...[
                if (i > 0) Divider(height: 1, color: AppColors.ink.withValues(alpha: 0.06)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: const TextStyle(fontSize: 15.5, color: AppColors.inkMuted)),
                    const SizedBox(width: 16),
                    Expanded(child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontSize: 15.5, color: AppColors.inkSoft))),
                  ]),
                ),
              ],
            ]),
          ),
          const SizedBox(height: 10),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Text('Ask your administrator to change anything in this section. They change it in the ERP web app.', style: TextStyle(fontSize: 14, color: AppColors.inkSoft, height: 1.4)),
          ),
          const SizedBox(height: 8),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Text('Your photo is saved to the ERP, where HR sees it too.', style: TextStyle(fontSize: 13, color: AppColors.inkMuted)),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
        child: Text(text, style: const TextStyle(fontSize: 14, letterSpacing: 1, fontWeight: FontWeight.w500, color: AppColors.inkSoft)),
      );
}
