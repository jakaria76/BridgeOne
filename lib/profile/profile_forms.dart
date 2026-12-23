import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../auth/auth_service.dart';
import '../core/app_icons.dart';
import '../core/theme.dart';
import 'profile_api.dart';
import 'profile_photo.dart';
import '../widgets/animated_logo.dart';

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
        child: busy ? const SizedBox(width: 18, height: 18, child: LogoLoader()) : Text(label),
      );
}

/// A page on the app's canvas under a white title band: leading button, title and an action.
class _FormPage extends StatelessWidget {
  const _FormPage({required this.leading, required this.title, required this.children, this.action});
  final Widget leading;
  final String title;
  final Widget? action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: _canvas,
        body: Column(children: [
          Container(
            decoration: const BoxDecoration(color: Colors.white, border: Border(bottom: BorderSide(color: _line))),
            padding: EdgeInsets.fromLTRB(8, MediaQuery.paddingOf(context).top + 10, 16, 10),
            child: Row(children: [
              leading,
              const SizedBox(width: 6),
              Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.ink))),
              ?action,
            ]),
          ),
          Expanded(
            // A short form: every part is built, so nothing below the fold is missing.
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 32 + MediaQuery.paddingOf(context).bottom),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
            ),
          ),
        ]),
      );
}

const _canvas = Color(0xFFF2F5FA);
const _line = Color(0xFFE6ECF3);
const _fieldFill = Color(0xFFF6F8FC);

/// A white rounded card, as on the Sales tab.
BoxDecoration _card() => BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFEDF1F6)),
      boxShadow: const [BoxShadow(color: Color(0x0A0F172A), blurRadius: 14, offset: Offset(0, 4))],
    );

const _boxRadius = BorderRadius.all(Radius.circular(16));

/// A label above a rounded white field.
class _Field extends StatelessWidget {
  const _Field({required this.label, required this.controller, this.fieldKey, this.enabled = true, this.obscure = false, this.keyboard, this.onChanged, this.onSubmitted, this.capitalization = TextCapitalization.none, this.action, this.icon, this.prefix, this.fill = Colors.white});
  final String label;

  /// The app's icon for [label], left in the field.
  final String? icon;

  /// A plain leading widget, when there is no app icon for the field.
  final Widget? prefix;

  /// White on the canvas; a soft grey inside a white card.
  final Color fill;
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
        Padding(padding: const EdgeInsets.only(left: 2, bottom: 8), child: Text(label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.inkSoft))),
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
          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500, color: AppColors.ink),
          decoration: InputDecoration(
            filled: true,
            fillColor: fill,
            prefixIcon: icon != null ? Padding(padding: const EdgeInsets.fromLTRB(12, 10, 10, 10), child: AppIcon(icon!, fallback: Icons.edit_rounded, size: 30)) : prefix == null ? null : Padding(padding: const EdgeInsets.fromLTRB(12, 10, 10, 10), child: prefix),
            prefixIconConstraints: const BoxConstraints(minWidth: 52, minHeight: 50),
            contentPadding: EdgeInsets.fromLTRB(icon == null && prefix == null ? 18 : 4, 18, 18, 18),
            border: border(_line),
            enabledBorder: border(_line),
            disabledBorder: border(_line),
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
        padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
        decoration: BoxDecoration(color: const Color(0xFFEFF4FF), borderRadius: _boxRadius, border: Border.all(color: const Color(0xFFDCE6FD))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: AppColors.accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(9)),
            child: const Icon(Icons.info_rounded, size: 18, color: AppColors.accent),
          ),
          const SizedBox(width: 12),
          Expanded(child: Padding(padding: const EdgeInsets.only(top: 4), child: Text(text, style: const TextStyle(fontSize: 14.5, height: 1.45, color: AppColors.inkSoft)))),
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
    final rules = _rules;
    final met = rules.where((r) => r.$2).length;
    final strength = rules.isEmpty ? 0.0 : met / rules.length;
    final meter = strength == 1 ? AppColors.success : strength >= 0.5 ? const Color(0xFFF59E0B) : AppColors.danger;
    Widget lead(IconData i) => Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: AppColors.accent.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
          child: Icon(i, size: 18, color: AppColors.accent),
        );
    return _FormPage(
      leading: IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink)),
      title: 'Change password',
      children: [
        // What happens on a change, on the blue card the profile uses.
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF60A5FA), Color(0xFF2563EB), Color(0xFF1E40AF)]),
            boxShadow: [BoxShadow(color: const Color(0xFF2563EB).withValues(alpha: 0.28), blurRadius: 22, offset: const Offset(0, 10))],
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 56,
              height: 56,
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(17)),
              child: const AppIcon('Change password', fallback: Icons.lock_reset_rounded, size: 38),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Keep your account safe', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white, height: 1.2)),
                const SizedBox(height: 6),
                Text('You will stay signed in on this device. Your other devices will be signed out.', style: TextStyle(fontSize: 13.5, height: 1.4, color: Colors.white.withValues(alpha: 0.9))),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
          decoration: _card(),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Field(label: 'Current password', fieldKey: const ValueKey('pw-current'), controller: _current, enabled: !_saving, obscure: !_show, onChanged: changed, action: TextInputAction.next, prefix: lead(Icons.lock_outline_rounded), fill: _fieldFill),
            const Divider(height: 18, thickness: 1, color: Color(0xFFF0F3F7)),
            const SizedBox(height: 6),
            _Field(label: 'New password', fieldKey: const ValueKey('pw-new'), controller: _next, enabled: !_saving, obscure: !_show, onChanged: changed, action: TextInputAction.next, prefix: lead(Icons.key_rounded), fill: _fieldFill),
            // How strong the new one is: a bar, then each rule ticked as it is met.
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              decoration: BoxDecoration(color: _fieldFill, borderRadius: _boxRadius, border: Border.all(color: _line)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Expanded(child: Text('Password strength', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.inkSoft))),
                  Text('$met of ${rules.length}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _next.text.isEmpty ? AppColors.inkMuted : meter)),
                ]),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: strength),
                    duration: const Duration(milliseconds: 220),
                    builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 6, backgroundColor: const Color(0xFFE3E8F0), color: meter),
                  ),
                ),
                const SizedBox(height: 8),
                for (final (text, ok) in rules)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        child: ok
                            ? const Icon(Icons.check_circle_rounded, key: ValueKey(true), size: 20, color: AppColors.success)
                            : Container(key: const ValueKey(false), width: 20, height: 20, alignment: Alignment.center, child: Container(width: 14, height: 14, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: const Color(0xFFB8C2D1), width: 2)))),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Text(text, style: TextStyle(fontSize: 14.5, color: ok ? AppColors.success : AppColors.inkSoft, fontWeight: ok ? FontWeight.w600 : FontWeight.w400))),
                    ]),
                  ),
              ]),
            ),
            _Field(label: 'Confirm new password', fieldKey: const ValueKey('pw-again'), controller: _again, enabled: !_saving, obscure: !_show, onChanged: changed, onSubmitted: (_) => _save(), action: TextInputAction.done, prefix: lead(Icons.verified_user_outlined), fill: _fieldFill),
            if (mismatch)
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 10),
                child: Row(children: [
                  Icon(Icons.error_outline_rounded, size: 18, color: AppColors.danger),
                  SizedBox(width: 6),
                  Expanded(child: Text('The passwords do not match.', style: TextStyle(color: AppColors.danger, fontSize: 14))),
                ]),
              )
            else if (_matches)
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 10),
                child: Row(children: [
                  Icon(Icons.done_all_rounded, size: 18, color: AppColors.success),
                  SizedBox(width: 6),
                  Expanded(child: Text('The passwords match.', style: TextStyle(color: AppColors.success, fontSize: 14, fontWeight: FontWeight.w600))),
                ]),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _show = !_show),
                icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 20),
                label: Text(_show ? 'Hide passwords' : 'Show passwords'),
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4), textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
              ),
            ),
          ]),
        ),
        if (_error != null)
          Container(
            margin: const EdgeInsets.only(top: 14),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.08), borderRadius: _boxRadius, border: Border.all(color: AppColors.danger.withValues(alpha: 0.25))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.error_outline_rounded, size: 20, color: AppColors.danger),
              const SizedBox(width: 10),
              Expanded(child: Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 14.5, height: 1.35))),
            ]),
          ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _ready && !_saving ? _save : null,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(56),
            shape: const RoundedRectangleBorder(borderRadius: _boxRadius),
            disabledBackgroundColor: const Color(0xFFE3E7EF),
            disabledForegroundColor: AppColors.inkMuted,
            textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          child: _saving ? const SizedBox(width: 22, height: 22, child: LogoLoader(color: Colors.white)) : const Text('Update password'),
        ),
        const SizedBox(height: 18),
        const Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: EdgeInsets.only(top: 1), child: Icon(Icons.support_agent_rounded, size: 18, color: AppColors.inkMuted)),
          SizedBox(width: 6),
          Flexible(child: Text('Forgot your current password? Ask your administrator to reset it.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: AppColors.inkSoft))),
        ]),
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
    Widget photoButton(String label, IconData icon, ImageSource source) => TextButton.icon(
          onPressed: _saving ? null : () => _pick(source),
          icon: Icon(icon, size: 20),
          label: Text(label),
          style: TextButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: 0.18),
            foregroundColor: Colors.white,
            disabledForegroundColor: Colors.white60,
            side: BorderSide(color: Colors.white.withValues(alpha: 0.45)),
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            shape: const StadiumBorder(),
            textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
          ),
        );
    final fixed = <(String, String, String, IconData)>[
      ('Employee ID', p.employeeCode ?? '—', 'My Profile HR', Icons.badge_rounded),
      ('Designation', p.designation ?? (p.isSR ? 'SR' : '—'), 'Designation', Icons.work_rounded),
      ('Role & permissions', p.isMaster ? 'Master account' : (p.roleName ?? '—'), 'Team Access', Icons.admin_panel_settings_rounded),
      ('Default branch', p.office ?? p.company ?? '—', 'Default branch', Icons.store_rounded),
      if (p.department != null) ('Department', p.department!, 'Company', Icons.apartment_rounded),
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
          // The photo on the blue card the profile page opens with.
          Container(
            padding: const EdgeInsets.fromLTRB(18, 22, 18, 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF60A5FA), Color(0xFF2563EB), Color(0xFF1E40AF)]),
              boxShadow: [BoxShadow(color: const Color(0xFF2563EB).withValues(alpha: 0.28), blurRadius: 22, offset: const Offset(0, 10))],
            ),
            child: Column(children: [
              Stack(clipBehavior: Clip.none, children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 2.5)),
                  child: ProfileAvatar(
                    userId: _removePhoto ? '' : user.id,
                    initials: user.initials,
                    gender: user.gender,
                    preview: _photo,
                    background: const LinearGradient(colors: [AppColors.accentSoft, AppColors.accentSoft]),
                    foreground: AppColors.accentStrong,
                  ),
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: const [BoxShadow(color: Color(0x33101A5C), blurRadius: 8, offset: Offset(0, 3))],
                      border: Border.all(color: AppColors.accentSoft, width: 2),
                    ),
                    child: const Icon(Icons.photo_camera_rounded, size: 17, color: AppColors.accentStrong),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              Text(_name.text.trim().isEmpty ? user.name : _name.text.trim(), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white)),
              const SizedBox(height: 4),
              Text('A square photo works best. Up to 1 MB — JPG or PNG.', textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, color: Colors.white.withValues(alpha: 0.85))),
              const SizedBox(height: 14),
              Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [
                photoButton('Camera', Icons.photo_camera_rounded, ImageSource.camera),
                photoButton('Gallery', Icons.photo_library_rounded, ImageSource.gallery),
              ]),
              if ((_hasPhoto && !_removePhoto) || _photo != null)
                TextButton.icon(
                  onPressed: _saving ? null : () => setState(() {
                    _photo = null;
                    _removePhoto = _hasPhoto;
                  }),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Remove photo'),
                  style: TextButton.styleFrom(foregroundColor: const Color(0xFFFFD1DA), textStyle: const TextStyle(fontWeight: FontWeight.w600)),
                ),
            ]),
          ),
          const SizedBox(height: 24),
          const _Section('Your details'),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
            decoration: _card(),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Field(label: 'Display name', icon: 'My Profile Account', fill: _fieldFill, fieldKey: const ValueKey('profile-name'), controller: _name, enabled: !_saving, onChanged: changed, capitalization: TextCapitalization.words, action: TextInputAction.next),
              _Field(label: 'Mobile', icon: 'Phone', fill: _fieldFill, fieldKey: const ValueKey('profile-phone'), controller: _phone, enabled: !_saving, onChanged: changed, keyboard: TextInputType.phone, action: TextInputAction.next),
              if (p.linked)
                _Field(label: 'Email', icon: 'Email', fill: _fieldFill, fieldKey: const ValueKey('profile-email'), controller: _email, enabled: !_saving, onChanged: changed, keyboard: TextInputType.emailAddress, action: TextInputAction.done, onSubmitted: (_) => _save()),
            ]),
          ),
          const SizedBox(height: 12),
          const _Note('You sign in with your mobile number, so a new one is your new sign-in.'),
          if (_error != null)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              decoration: BoxDecoration(color: const Color(0xFFFFF1F3), borderRadius: _boxRadius, border: Border.all(color: const Color(0xFFFBD5DC))),
              child: Row(children: [
                const Icon(Icons.error_outline_rounded, color: AppColors.danger, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text(_error!, style: const TextStyle(color: Color(0xFFBE123C), fontSize: 14.5, fontWeight: FontWeight.w500))),
              ]),
            ),
          const SizedBox(height: 24),
          const _Section('Set by your administrator'),
          DecoratedBox(
            decoration: _card(),
            child: Column(children: [
              for (final (i, (label, value, icon, fallback)) in fixed.indexed) ...[
                if (i > 0) const Divider(height: 1, thickness: 1, color: Color(0xFFF0F3F7)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                  child: Row(children: [
                    AppIcon(icon, fallback: fallback, color: AppColors.inkMuted, size: 36),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(label, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                        const SizedBox(height: 2),
                        Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink)),
                      ]),
                    ),
                    const Icon(Icons.lock_outline_rounded, size: 18, color: Color(0xFFB4BFCD)),
                  ]),
                ),
              ],
            ]),
          ),
          const SizedBox(height: 12),
          const _Note('Ask your administrator to change anything in this section. They change it in the ERP web app.'),
          const SizedBox(height: 14),
          const Text('Your photo is saved to the ERP, where HR sees it too.', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: AppColors.inkMuted)),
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
        padding: const EdgeInsets.fromLTRB(6, 0, 2, 10),
        child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
      );
}
