import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../auth/auth_service.dart';
import '../core/app_icons.dart';
import '../core/theme.dart';
import '../hr/leave_screen.dart' show HrProblem;
import '../profile/profile_forms.dart' show PillButton;
import '../profile/profile_photo.dart';
import '../sales/quotation_form_screen.dart' show SalesTapField;
import '../sales/report_screen.dart' show SalesPickSheet;
import '../widgets/animated_logo.dart';
import '../widgets/menu_list.dart';
import 'company_api.dart';
import 'settings_widgets.dart';

/// Company profile: the company, the branch the login works in and its offices, with each
/// office's logo. Those who may not edit them in the ERP see them without Save.
class CompanyProfileScreen extends StatefulWidget {
  const CompanyProfileScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CompanyProfileScreen(auth: auth)));

  @override
  State<CompanyProfileScreen> createState() => _CompanyProfileScreenState();
}

class _CompanyProfileScreenState extends State<CompanyProfileScreen> {
  late final _api = CompanyApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name, store: ProfilePhotos.store);
  final _companyAddress = TextEditingController(), _companyMail = TextEditingController();
  final _unitAddress = TextEditingController(), _unitContact = TextEditingController(), _unitMail = TextEditingController();
  final _officeAddress = TextEditingController(), _officePhone = TextEditingController(), _officeMail = TextEditingController(), _officeBin = TextEditingController();
  late final _all = [_companyAddress, _companyMail, _unitAddress, _unitContact, _unitMail, _officeAddress, _officePhone, _officeMail, _officeBin];

  CompanyProfile? _profile;
  OfficeInfo? _office;
  Uint8List? _logo;
  String? _error;
  bool _saving = false, _uploading = false;

  @override
  void initState() {
    super.initState();
    for (final c in _all) {
      c.addListener(_typed);
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  void _typed() {
    if (_profile != null && mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final p = await _api.load();
      if (!mounted) return;
      _profile = null;
      _companyAddress.text = p.company.address;
      _companyMail.text = p.company.email;
      _unitAddress.text = p.unit.address;
      _unitContact.text = p.unit.contact;
      _unitMail.text = p.unit.email;
      final keep = p.offices.where((o) => o.id == _office?.id).firstOrNull ?? p.offices.where((o) => o.name == widget.auth.user?.office).firstOrNull ?? p.offices.firstOrNull;
      _showOffice(keep);
      setState(() => _profile = p);
    } on CompanyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _showOffice(OfficeInfo? o) {
    _office = o;
    _officeAddress.text = o?.address ?? '';
    _officePhone.text = o?.phone ?? '';
    _officeMail.text = o?.email ?? '';
    _officeBin.text = o?.bin ?? '';
    _logo = null;
    final key = o?.logoKey;
    if (key != null) {
      _api.logo(key).then((bytes) {
        if (mounted && _office?.id == o!.id && _office?.logoKey == key) setState(() => _logo = bytes);
      });
    }
  }

  static bool _differs(TextEditingController c, String? was) => c.text.trim() != (was ?? '').trim();
  bool get _companyChanged => _profile != null && (_differs(_companyAddress, _profile!.company.address) || _differs(_companyMail, _profile!.company.email));
  bool get _unitChanged => _profile != null && (_differs(_unitAddress, _profile!.unit.address) || _differs(_unitContact, _profile!.unit.contact) || _differs(_unitMail, _profile!.unit.email));
  bool get _officeChanged {
    final o = _office;
    return _profile != null && o != null && (_differs(_officeAddress, o.address) || _differs(_officePhone, o.phone) || _differs(_officeMail, o.email) || _differs(_officeBin, o.bin));
  }

  bool get _changed => _companyChanged || _unitChanged || _officeChanged;

  Future<void> _save() async {
    final p = _profile!;
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      await _api.save(
        company: _companyChanged ? (id: p.company.id, address: _companyAddress.text, email: _companyMail.text) : null,
        unit: _unitChanged ? (id: p.unit.id, address: _unitAddress.text, contact: _unitContact.text, email: _unitMail.text) : null,
        office: _officeChanged ? (id: _office!.id, address: _officeAddress.text, phone: _officePhone.text, email: _officeMail.text, bin: _officeBin.text) : null,
      );
      if (!mounted) return;
      settingsToast(context, 'Company profile saved.');
      await _load();
    } on CompanyException catch (e) {
      if (mounted) settingsToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _discard(String question) async =>
      !_changed || await settingsConfirm(context, title: 'Leave without saving?', text: question, action: 'Leave');

  Future<void> _pickOffice() async {
    final p = _profile!;
    final id = await showModalBottomSheet<String>(context: context, isScrollControlled: true, builder: (_) => SalesPickSheet(title: 'Office', options: [for (final o in p.offices) (id: o.id, name: o.name)]));
    if (id == null || id == _office?.id || !mounted) return;
    if (_officeChanged && !await settingsConfirm(context, title: 'Change office?', text: 'What you changed for ${_office!.name} is not saved.', action: 'Change')) return;
    if (mounted) setState(() => _showOffice(p.offices.firstWhere((o) => o.id == id)));
  }

  Future<void> _changeLogo() async {
    final office = _office!;
    try {
      final bytes = await ProfilePhotos.pick(ImageSource.gallery);
      if (bytes == null || !mounted) return;
      setState(() => _uploading = true);
      await _api.setLogo(office.id, bytes);
      // The key is new; what is being typed stays.
      final fresh = (await _api.load()).offices.where((o) => o.id == office.id).firstOrNull;
      if (!mounted) return;
      setState(() {
        _logo = bytes;
        final p = _profile!;
        if (fresh != null) {
          final merged = OfficeInfo(id: office.id, name: office.name, address: office.address, email: office.email, phone: office.phone, bin: office.bin, logoKey: fresh.logoKey);
          _office = merged;
          _profile = CompanyProfile(company: p.company, unit: p.unit, offices: [for (final o in p.offices) o.id == office.id ? merged : o], mayEditCompany: p.mayEditCompany, mayEditUnit: p.mayEditUnit);
        }
      });
      settingsToast(context, 'Logo of ${office.name} changed.');
    } on PhotoException catch (e) {
      if (mounted) settingsToast(context, e.message.replaceAll('photo', 'logo'), error: true);
    } on CompanyException catch (e) {
      if (mounted) settingsToast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _profile;
    final mayEdit = p != null && (p.mayEditCompany || p.mayEditUnit);
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (await _discard('What you changed is not saved.')) navigator.pop();
      },
      child: SettingsPage(
        title: 'Company profile',
        action: mayEdit ? PillButton(label: 'Save', busy: _saving, onPressed: _changed ? _save : null) : null,
        children: [
          if (_error != null) HrProblem(text: _error!, onRetry: _load),
          if (p == null && _error == null) const Padding(padding: EdgeInsets.all(48), child: Center(child: LogoLoader())),
          if (p != null) ...[
            if (_office != null) _logoBox(p),
            const SettingsLabel('COMPANY'),
            SettingsField(label: 'Company address', controller: _companyAddress, enabled: p.mayEditCompany && !_saving, lines: 3, max: 500),
            SettingsField(label: 'Company mail', controller: _companyMail, enabled: p.mayEditCompany && !_saving, keyboard: TextInputType.emailAddress, max: 254),
            const SettingsLabel('BUSINESS UNIT'),
            SettingsField(label: 'Business unit address', controller: _unitAddress, enabled: p.mayEditUnit && !_saving, lines: 3, max: 500),
            SettingsField(label: 'Business unit contact', controller: _unitContact, enabled: p.mayEditUnit && !_saving, keyboard: TextInputType.phone, max: 30),
            SettingsField(label: 'Business unit mail', controller: _unitMail, enabled: p.mayEditUnit && !_saving, keyboard: TextInputType.emailAddress, max: 254),
            if (_office != null) ...[
              const SettingsLabel('OFFICE'),
              SalesTapField(key: const Key('company-office'), label: 'Office', value: _office!.name, icon: Icons.expand_more_rounded, onTap: _saving || p.offices.length < 2 ? null : _pickOffice),
              const SizedBox(height: 14),
              SettingsField(label: 'Office address', controller: _officeAddress, enabled: p.mayEditUnit && !_saving, lines: 3, max: 500),
              SettingsField(label: 'Office phone', controller: _officePhone, enabled: p.mayEditUnit && !_saving, keyboard: TextInputType.phone, max: 30),
              SettingsField(label: 'Office email', controller: _officeMail, enabled: p.mayEditUnit && !_saving, keyboard: TextInputType.emailAddress, max: 254),
              SettingsField(label: 'BIN number', controller: _officeBin, enabled: p.mayEditUnit && !_saving, max: 30),
            ],
            const SettingsLabel('SET BY YOUR ADMINISTRATOR'),
            SettingsGroup(children: [
              SettingsFact('Company name', p.company.name),
              SettingsFact('Business unit', p.unit.name),
              SettingsFact('Date format', p.unit.dateFormat),
            ]),
            const SizedBox(height: 14),
            Text(
              mayEdit ? 'Terms & conditions and the office and warehouse list are edited in the web app. Saving here leaves them untouched.' : 'You can see this page, but only those with edit permission in the ERP can change it.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, height: 1.4, color: AppColors.inkMuted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _logoBox(CompanyProfile p) => Column(children: [
        Container(
          width: 190,
          height: 116,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), boxShadow: const [BoxShadow(color: Color(0x1A1E1B4B), blurRadius: 10, offset: Offset(0, 4))]),
          child: Center(
            child: _uploading
                ? const LogoLoader()
                : _logo != null
                    ? Image.memory(_logo!, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, size: 40, color: AppColors.inkMuted))
                    : const Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.image_outlined, size: 38, color: AppColors.inkMuted),
                        SizedBox(height: 4),
                        Flexible(child: Text('No logo yet', style: TextStyle(color: AppColors.inkMuted))),
                      ]),
          ),
        ),
        const SizedBox(height: 10),
        Text('Logo of ${_office!.name}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 14.5, color: AppColors.inkSoft)),
        if (p.mayEditUnit) ...[
          const Text('Up to 1 MB, JPG or PNG', textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: _uploading || _saving ? null : _changeLogo,
            style: TextButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.75),
              foregroundColor: AppColors.accentStrong,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              minimumSize: const Size(0, 50),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              textStyle: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500),
            ),
            icon: const Icon(Icons.upload_rounded),
            label: Text(_office!.logoKey == null ? 'Add logo' : 'Change logo'),
          ),
        ],
      ]);
}

/// Change Branch: the business unit the office modules open in, as the switcher in the ERP's top bar.
class ChangeBranchScreen extends StatefulWidget {
  const ChangeBranchScreen({super.key, required this.auth});
  final AuthService auth;

  static Future<void> open(BuildContext context, AuthService auth) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChangeBranchScreen(auth: auth)));

  @override
  State<ChangeBranchScreen> createState() => _ChangeBranchScreenState();
}

class _ChangeBranchScreenState extends State<ChangeBranchScreen> {
  late final _api = CompanyApi(widget.auth.db, userId: widget.auth.user!.id, userName: widget.auth.user!.name);
  List<Branch>? _units;
  Branch? _current;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final b = await _api.branches();
      if (!mounted) return;
      setState(() {
        _units = b.units;
        _current = b.current;
      });
    } on CompanyException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final units = _units, current = _current;
    return MenuPage(
      title: 'Branch',
      toggle: false,
      loading: units == null && _error == null ? const Center(child: LogoLoader()) : null,
      children: [
        if (_error != null) HrProblem(text: _error!, onRetry: _load),
        if (units != null && current != null) ...[
          // Where the office modules open now, on the blue card the profile uses.
          Container(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF60A5FA), Color(0xFF2563EB), Color(0xFF1E40AF)]),
              boxShadow: [BoxShadow(color: const Color(0xFF2563EB).withValues(alpha: 0.28), blurRadius: 22, offset: const Offset(0, 10))],
            ),
            child: Row(children: [
              Container(
                width: 60,
                height: 60,
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
                child: const AppIcon('Branches', fallback: Icons.account_tree_rounded, size: 42),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Current Branch', style: TextStyle(fontSize: 13.5, color: Colors.white.withValues(alpha: 0.85))),
                  const SizedBox(height: 2),
                  Text(current.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white, height: 1.2)),
                  if (current.email.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white.withValues(alpha: 0.55))),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.mail_outline_rounded, size: 13, color: Colors.white),
                        const SizedBox(width: 4),
                        Flexible(child: Text(current.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white))),
                      ]),
                    ),
                  ],
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 16),
          const SettingsNote('Sales, Purchase, Inventory, Accounts and Items open in this branch. HR and Route to Market follow your own office.'),
        ],
      ],
    );
  }
}
