import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:image_picker/image_picker.dart';

import '../api/api_client.dart';
import '../api/profile_service.dart';
import '../config/app_config.dart';
import '../main.dart';
import 'blocked_accounts_screen.dart';
import 'login_screen.dart';
import '../theme/enclavd_theme.dart';
import '../widgets/ui/desktop_frame.dart';
import '../widgets/error_view.dart';
import '../utils/user_facing_errors.dart';
import '../widgets/enclavd_avatar.dart';
import '../widgets/field_icon.dart';
import '../widgets/ui/app_button.dart';
import '../widgets/ui/app_dialog.dart';
import '../widgets/ui/app_surface.dart';
import '../services/analytics_service.dart';

class AccountSettingsScreen extends StatefulWidget {
  const AccountSettingsScreen(
      {super.key, this.profile, this.api, this.avatarPicker});

  /// Injected for tests (real screen resolves AppServices.current).
  final ProfileService? profile;

  /// Used for the public geo lookups (countries/cities).
  final ApiClient? api;

  /// Test seam: how an avatar file is picked.
  final Future<XFile?> Function()? avatarPicker;

  @override
  State<AccountSettingsScreen> createState() => _AccountSettingsScreenState();
}

class _GeoCountry {
  const _GeoCountry({required this.id, required this.name, this.code = ''});

  final int id;
  final String name;
  final String code;
}

class _GeoCity {
  const _GeoCity({required this.id, required this.name});

  final int id;
  final String name;
}

class _AccountSettingsScreenState extends State<AccountSettingsScreen> {
  AppServices? _services;

  final _fullNameController = TextEditingController();
  final _bioController = TextEditingController();
  final _emailController = TextEditingController();
  final _scroll = ScrollController();

  AccountSettings? _account;
  bool _loading = true;
  bool _saving = false;
  bool _deleting = false;
  String? _error;

  String _gender = 'NONE';
  String? _birthdate; // 'Y-m-d'
  bool _privacyLocation = true;
  bool _privacyGender = true;
  bool _privacyBirthday = true;
  int? _countryId;
  int? _regionId;
  int? _cityId;
  String _countryName = '';
  String _cityName = '';

  Uint8List? _pendingAvatar; // picked but not yet uploaded
  String _avatarDataUrl = ''; // the upload payload (data URL)

  List<_GeoCountry> _countries = const [];
  List<_GeoCity> _cities = const [];

  ProfileService get _profile => widget.profile ?? _services!.profile;
  ApiClient get _api => widget.api ?? _services!.apiClient;

  @override
  void initState() {
    super.initState();
    trackScreen('/settings/account');
    _load();
  }

  @override
  void dispose() {
    _fullNameController.dispose();
    _bioController.dispose();
    _emailController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (widget.profile == null || widget.api == null) {
      _services ??= AppServices.current ?? await AppServices.create();
    }
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final account = await _profile.fetchSelf();
      if (!mounted) return;
      _emailController.text = account.email;
      _fullNameController.text = account.fullName;
      _bioController.text = account.bio;
      _gender = account.gender.isEmpty ? 'NONE' : account.gender;
      _birthdate = account.birthdate;
      _privacyLocation = account.privacyLocation;
      _privacyGender = account.privacyGender;
      _privacyBirthday = account.privacyBirthday;
      _countryId = account.geoCountry;
      _regionId = account.geoRegion;
      _cityId = account.geoCity;
      setState(() {
        _account = account;
        _loading = false;
      });
      // Best-effort geo name resolution; failures just leave the ids.
      _resolveGeoNames(account);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error =
            userFacingError(e, fallback: 'Failed to load account settings.');
        _loading = false;
      });
    }
  }

  Future<void> _resolveGeoNames(AccountSettings account) async {
    try {
      final json = await _api.getJson('/handlers/geo/get_countries.php');
      final data = json['data'];
      if (data is List) {
        final countries = data
            .whereType<Map<String, dynamic>>()
            .map((m) => _GeoCountry(
                  id: (m['id'] as num?)?.toInt() ?? 0,
                  name: m['name'] as String? ?? '',
                  code: m['code'] as String? ?? '',
                ))
            .toList();
        if (!mounted) return;
        setState(() => _countries = countries);
        final country = account.geoCountry;
        if (country != null) {
          final match = countries.where((c) => c.id == country).toList();
          if (match.isNotEmpty && mounted) {
            setState(() => _countryName = match.first.name);
          }
          if (account.geoCity != null) {
            await _loadCities(country, keepCity: account.geoCity);
          }
        }
      }
    } catch (_) {
      // Names are cosmetic; ids still save fine.
    }
  }

  Future<void> _loadCities(int countryId, {int? keepCity}) async {
    try {
      final json = await _api.getJson('/handlers/geo/get_cities.php',
          query: {'country_id': '$countryId'});
      final data = json['data'];
      if (data is! List) return;
      final cities = data
          .whereType<Map<String, dynamic>>()
          .map((m) => _GeoCity(
                id: (m['id'] as num?)?.toInt() ?? 0,
                name: m['name'] as String? ?? '',
              ))
          .toList();
      if (!mounted) return;
      setState(() {
        _cities = cities;
        if (keepCity != null) {
          final match = cities.where((c) => c.id == keepCity).toList();
          if (match.isNotEmpty) _cityName = match.first.name;
        }
      });
    } catch (_) {
      // Cosmetic; the ids still save fine.
    }
  }

  Future<void> _pickAvatar() async {
    try {
      final file = await (widget.avatarPicker ??
          () => ImagePicker().pickImage(
                source: ImageSource.gallery,
                maxWidth: 800,
                maxHeight: 800,
                imageQuality: 85,
              ))();
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _pendingAvatar = bytes;
        _avatarDataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      });
    } catch (_) {
      // A picker failure must not be silent: the user tapped Change.
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:
            Text('Could not open your photos. Please check the app\'s photo '
                'permission and try again.'),
        duration: Duration(seconds: 3),
      ));
    }
  }

  Future<void> _pickBirthdate() async {
    final initial = _birthdate != null ? DateTime.tryParse(_birthdate!) : null;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial ?? DateTime(2000, 1, 1),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      helpText: 'Date of birth',
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          datePickerTheme: DatePickerThemeData(
            backgroundColor: context.enclavd.card,
            surfaceTintColor: Colors.transparent,
          ),
        ),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _birthdate = '${picked.year.toString().padLeft(4, '0')}-'
          '${picked.month.toString().padLeft(2, '0')}-'
          '${picked.day.toString().padLeft(2, '0')}';
    });
  }

  Future<void> _pickCountry() async {
    final picked = await showModalBottomSheet<_GeoCountry>(
      context: context,
      backgroundColor: context.enclavd.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => _GeoPickerSheet(
        title: 'Country',
        countries: _countries,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _countryId = picked.id;
      _countryName = picked.name;
      _regionId = null;
      _cityId = null;
      _cityName = '';
      _cities = const [];
    });
    // Load the city list for the chosen country (lazy, like the site).
    await _loadCities(picked.id);
  }

  Future<void> _pickCity() async {
    final countryId = _countryId;
    if (countryId == null) return;
    if (_cities.isEmpty) await _loadCities(countryId);
    if (!mounted) return;
    final picked = await showModalBottomSheet<_GeoCity>(
      context: context,
      backgroundColor: context.enclavd.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => _CityPickerSheet(cities: _cities),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _cityId = picked.id;
      _cityName = picked.name;
    });
  }

  Future<void> _save() async {
    final bio = _bioController.text.trim();
    if (bio.runes.length > kMaxBioChars) {
      // The field's own cap counts graphemes; the server counts code
      // points (mb_strlen), so multi-code-point text can still exceed.
      if (!mounted) return;
      setState(() {
        _error = 'Bio must be $kMaxBioChars characters or fewer.';
      });
      _revealError();
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    // Fields first, then the avatar; each step reports its own failure.
    try {
      await _profile.updateProfile(
        fullName: _fullNameController.text.trim(),
        bio: bio,
        birthdate: _birthdate,
        gender: _gender,
        geoCountry: _countryId,
        geoRegion: _regionId,
        geoCity: _cityId,
        privacyLocation: _privacyLocation,
        privacyGender: _privacyGender,
        privacyBirthday: _privacyBirthday,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = userFacingError(e,
            fallback: 'Could not save your changes. Please try again.');
      });
      _revealError();
      return;
    }
    if (_avatarDataUrl.isNotEmpty) {
      try {
        await _profile.uploadAvatar(_avatarDataUrl);
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _saving = false;
          _error = userFacingError(e,
              fallback:
                  'Your new profile picture could not be saved. Please try again.');
        });
        _revealError();
        return; // keep the picked preview so the user can retry
      }
    }
    if (!mounted) return;
    setState(() {
      _pendingAvatar = null;
      _avatarDataUrl = '';
      _saving = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Profile updated successfully!'),
      duration: Duration(seconds: 3),
    ));
    await _load(); // refresh the prefilled values
  }

  void _revealError() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(0,
        duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  Future<void> _changePassword() async {
    final current = TextEditingController();
    final next = TextEditingController();
    final confirm = TextEditingController();
    var showCurrent = false;
    var showNext = false;
    var showConfirm = false;
    String? error;

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: context.enclavd.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: context.enclavd.border),
          ),
          title: const Text('Change Password'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (error != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: context.enclavd.likeActive.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(error!,
                        style: TextStyle(
                            fontSize: 12.5, color: context.enclavd.likeActive)),
                  ),
                  const SizedBox(height: 10),
                ],
                _PasswordField(
                  controller: current,
                  label: 'Current Password',
                  obscure: !showCurrent,
                  onToggle: () =>
                      setDialogState(() => showCurrent = !showCurrent),
                ),
                const SizedBox(height: 10),
                _PasswordField(
                  controller: next,
                  label: 'New Password',
                  obscure: !showNext,
                  onToggle: () => setDialogState(() => showNext = !showNext),
                ),
                const SizedBox(height: 10),
                _PasswordField(
                  controller: confirm,
                  label: 'Confirm New Password',
                  obscure: !showConfirm,
                  onToggle: () =>
                      setDialogState(() => showConfirm = !showConfirm),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: context.enclavd.primaryButton),
              onPressed: () async {
                final currentText = current.text;
                final nextText = next.text;
                final confirmText = confirm.text;
                if (currentText.isEmpty ||
                    nextText.isEmpty ||
                    confirmText.isEmpty) {
                  setDialogState(
                      () => error = 'All password fields are required');
                  return;
                }
                try {
                  await _profile.changePassword(
                    currentPassword: currentText,
                    newPassword: nextText,
                    confirmPassword: confirmText,
                  );
                  if (context.mounted) Navigator.of(context).pop(true);
                } catch (e) {
                  setDialogState(() => error = userFacingError(e,
                      fallback: 'Failed to change the password.'));
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Password changed successfully!'),
        duration: Duration(seconds: 3),
      ));
    }
  }

  Future<void> _deleteAccount() async {
    final auth = _services?.auth;
    if (auth == null || _deleting) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final password = TextEditingController();
    final confirmation = TextEditingController();
    final ready = ValueNotifier<bool>(false);
    var obscure = true;
    var confirmed = false;

    await showAppDialog<void>(
      context: context,
      title: 'Delete account',
      message: 'This permanently deletes your account, profile and personal '
          'data. Your posts and comments are kept without your name. This '
          'cannot be undone.',
      cancelLabel: 'Cancel',
      confirmLabel: 'Delete forever',
      confirmVariant: AppButtonVariant.danger,
      spreadActions: true,
      confirmEnabled: ready,
      content: StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: password,
                obscureText: obscure,
                onChanged: (_) {
                  ready.value = password.text.isNotEmpty &&
                      confirmation.text.trim() == 'DELETE';
                  setDialogState(() {});
                },
                decoration: InputDecoration(
                  labelText: 'Password',
                  suffixIcon: IconButton(
                    icon: FaIcon(
                      obscure
                          ? FontAwesomeIcons.solidEye
                          : FontAwesomeIcons.solidEyeSlash,
                      size: 15,
                    ),
                    onPressed: () => setDialogState(() => obscure = !obscure),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: confirmation,
                textCapitalization: TextCapitalization.characters,
                onChanged: (_) {
                  ready.value = password.text.isNotEmpty &&
                      confirmation.text.trim() == 'DELETE';
                  setDialogState(() {});
                },
                decoration: const InputDecoration(
                  labelText: 'Type DELETE to confirm',
                ),
              ),
            ],
          );
        },
      ),
      onConfirm: (_) {
        confirmed = true;
        return true;
      },
    );
    ready.dispose();

    final passwordText = password.text;
    password.dispose();
    confirmation.dispose();
    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);
    try {
      await auth.deleteAccount(passwordText);
      if (!mounted) return;
      navigator.pushNamedAndRemoveUntil(LoginScreen.routeName, (_) => false);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _deleting = false);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text('Could not delete your account. Please try again.'),
        ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Account settings')),
      body: SafeArea(child: DesktopFrame(maxWidth: 680, child: _buildBody())),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_error != null && _account == null) {
      return ErrorView(message: _error!, onRetry: _load);
    }
    final account = _account!;
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.all(16),
      children: [
        if (_error != null) ...[
          _ErrorBanner(text: _error!),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            if (_pendingAvatar != null)
              ClipOval(
                child: Image.memory(
                  _pendingAvatar!,
                  width: 84,
                  height: 84,
                  fit: BoxFit.cover,
                ),
              )
            else
              EnclavdAvatar(
                size: 84,
                url: account.profilePictureUrl.startsWith('/')
                    ? '${AppConfig.apiBaseUrl}${account.profilePictureUrl}'
                    : account.profilePictureUrl,
                rank: account.rank,
              ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Profile Picture',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(
                    'JPEG, PNG, GIF or WebP. Images are resized to '
                    '800x800.',
                    style: TextStyle(
                        fontSize: 12, color: context.enclavd.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _pickAvatar,
                    icon: FaIcon(FontAwesomeIcons.image,
                        size: 13, color: context.enclavd.link),
                    label: Text(_pendingAvatar != null ? 'Replace' : 'Change'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: context.enclavd.link,
                      side: BorderSide(color: context.enclavd.border),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        _Field(
          label: 'Email',
          child: TextField(
            controller: _emailController,
            enabled: false,
            style: TextStyle(color: context.enclavd.textSecondary),
            decoration: _inputDecoration(),
          ),
        ),
        const SizedBox(height: 14),
        _Field(
          label: 'Full Name',
          child: TextField(
            controller: _fullNameController,
            style: TextStyle(color: context.enclavd.textPrimary),
            decoration: _inputDecoration(),
          ),
        ),
        const SizedBox(height: 14),
        _Field(
          label: 'Bio',
          child: TextField(
            controller: _bioController,
            maxLines: 3,
            maxLength: kMaxBioChars,
            style: TextStyle(color: context.enclavd.textPrimary),
            decoration: _inputDecoration(),
          ),
        ),
        const SizedBox(height: 6),
        _Field(
          label: 'Date of Birth',
          child: InkWell(
            onTap: _pickBirthdate,
            child: InputDecorator(
              decoration: _inputDecoration(),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _birthdate ?? 'Select your date of birth',
                      style: TextStyle(
                        color: _birthdate == null
                            ? context.enclavd.textSecondary
                            : context.enclavd.textPrimary,
                      ),
                    ),
                  ),
                  if (_birthdate != null)
                    InkWell(
                      onTap: () => setState(() => _birthdate = null),
                      child: FaIcon(FontAwesomeIcons.xmark,
                          size: 14, color: context.enclavd.textSecondary),
                    )
                  else
                    FaIcon(FontAwesomeIcons.calendar,
                        size: 14, color: context.enclavd.textSecondary),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        _Field(
          label: 'Gender',
          child: DropdownButtonFormField<String>(
            initialValue: _gender,
            dropdownColor: context.enclavd.cardSecondary,
            style: TextStyle(color: context.enclavd.textPrimary),
            decoration: _inputDecoration(),
            items: const [
              DropdownMenuItem(value: 'NONE', child: Text('Prefer not to say')),
              DropdownMenuItem(value: 'MALE', child: Text('Male')),
              DropdownMenuItem(value: 'FEMALE', child: Text('Female')),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _gender = v);
            },
          ),
        ),
        const SizedBox(height: 14),
        _Field(
          label: 'Country',
          child: InkWell(
            onTap: _pickCountry,
            child: InputDecorator(
              decoration: _inputDecoration(),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _countryName.isEmpty
                          ? (_countryId != null
                              ? 'Country #$_countryId'
                              : 'Select your country')
                          : _countryName,
                      style: TextStyle(
                        color: _countryName.isEmpty
                            ? context.enclavd.textSecondary
                            : context.enclavd.textPrimary,
                      ),
                    ),
                  ),
                  FaIcon(FontAwesomeIcons.chevronDown,
                      size: 12, color: context.enclavd.textSecondary),
                ],
              ),
            ),
          ),
        ),
        if (_countryId != null) ...[
          const SizedBox(height: 14),
          _Field(
            label: 'City',
            child: InkWell(
              onTap: _pickCity,
              child: InputDecorator(
                decoration: _inputDecoration(),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _cityName.isEmpty
                            ? (_cityId != null
                                ? 'City #$_cityId'
                                : 'Select your city')
                            : _cityName,
                        style: TextStyle(
                          color: _cityName.isEmpty
                              ? context.enclavd.textSecondary
                              : context.enclavd.textPrimary,
                        ),
                      ),
                    ),
                    FaIcon(FontAwesomeIcons.chevronDown,
                        size: 12, color: context.enclavd.textSecondary),
                  ],
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.enclavd.cardSecondary,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.enclavd.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Profile Privacy',
                  style: TextStyle(
                      color: context.enclavd.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                'Choose which details appear in the About tab of your profile.',
                style: TextStyle(
                    color: context.enclavd.textSecondary, fontSize: 12),
              ),
              const SizedBox(height: 4),
              _PrivacyCheck(
                label: 'Location',
                value: _privacyLocation,
                onChanged: (v) => setState(() => _privacyLocation = v),
              ),
              _PrivacyCheck(
                label: 'Gender',
                value: _privacyGender,
                onChanged: (v) => setState(() => _privacyGender = v),
              ),
              _PrivacyCheck(
                label: 'Birthday',
                value: _privacyBirthday,
                onChanged: (v) => setState(() => _privacyBirthday = v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        AppButton(
          label: 'Save Changes',
          icon: FontAwesomeIcons.floppyDisk,
          expand: true,
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.enclavd.cardSecondary,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.enclavd.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Password',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(
                      'Use the button to securely change your password.',
                      style: TextStyle(
                          fontSize: 12.5, color: context.enclavd.textSecondary),
                    ),
                  ],
                ),
              ),
              AppButton(
                label: 'Change Password',
                icon: FontAwesomeIcons.key,
                size: AppButtonSize.small,
                onPressed: _changePassword,
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        AppSurface(
          radius: 14,
          padding: const EdgeInsets.all(16),
          color: context.enclavd.cardSecondary,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Blocked accounts',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Manage the members you have blocked.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.enclavd.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              AppButton(
                label: 'Manage',
                size: AppButtonSize.small,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const BlockedAccountsScreen(),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.enclavd.cardSecondary,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.enclavd.error),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  FaIcon(
                    FontAwesomeIcons.triangleExclamation,
                    size: 14,
                    color: context.enclavd.error,
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'Danger zone',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Permanently delete your account and personal data. This '
                'cannot be undone.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: context.enclavd.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              AppButton(
                label: 'Delete account',
                variant: AppButtonVariant.danger,
                icon: FontAwesomeIcons.solidTrashCan,
                loading: _deleting,
                onPressed: _deleting ? null : _deleteAccount,
              ),
            ],
          ),
        ),
      ],
    );
  }

  InputDecoration _inputDecoration() => InputDecoration(
        filled: true,
        fillColor: context.enclavd.cardSecondary,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: context.enclavd.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: context.enclavd.border),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      );
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(label,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
        ),
        child,
      ],
    );
  }
}

class _PasswordField extends StatelessWidget {
  const _PasswordField({
    required this.controller,
    required this.label,
    required this.obscure,
    required this.onToggle,
  });

  final TextEditingController controller;
  final String label;
  final bool obscure;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      style: TextStyle(color: context.enclavd.textPrimary),
      decoration: InputDecoration(
        labelText: label,
        filled: true,
        fillColor: context.enclavd.cardSecondary,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: context.enclavd.border),
        ),
        suffixIcon: IconButton(
          onPressed: onToggle,
          icon: FaIcon(
              obscure ? FontAwesomeIcons.eye : FontAwesomeIcons.eyeSlash,
              size: 14,
              color: context.enclavd.textSecondary),
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.enclavd.likeActive.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: context.enclavd.likeActive.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          FaIcon(FontAwesomeIcons.triangleExclamation,
              size: 14, color: context.enclavd.likeActive),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: TextStyle(
                    fontSize: 12.5, color: context.enclavd.likeActive)),
          ),
        ],
      ),
    );
  }
}

class _GeoPickerSheet extends StatefulWidget {
  const _GeoPickerSheet({required this.title, required this.countries});

  final String title;
  final List<_GeoCountry> countries;

  @override
  State<_GeoPickerSheet> createState() => _GeoPickerSheetState();
}

class _GeoPickerSheetState extends State<_GeoPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final filtered = widget.countries
        .where((c) =>
            _query.isEmpty ||
            c.name.toLowerCase().contains(_query.toLowerCase()) ||
            c.code.toLowerCase().contains(_query.toLowerCase()))
        .toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.6,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: TextField(
                autofocus: true,
                style: TextStyle(color: context.enclavd.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Search ${widget.title.toLowerCase()}',
                  hintStyle: TextStyle(color: context.enclavd.textSecondary),
                  prefixIcon: FieldIcon(FontAwesomeIcons.magnifyingGlass,
                      size: 14, color: context.enclavd.textSecondary),
                  filled: true,
                  fillColor: context.enclavd.cardSecondary,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: context.enclavd.border),
                  ),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text('No matches found',
                          style:
                              TextStyle(color: context.enclavd.textSecondary)))
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, i) {
                        final c = filtered[i];
                        return ListTile(
                          dense: true,
                          title: Text(c.name,
                              style: const TextStyle(fontSize: 14)),
                          onTap: () => Navigator.of(context).pop(c),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CityPickerSheet extends StatefulWidget {
  const _CityPickerSheet({required this.cities});

  final List<_GeoCity> cities;

  @override
  State<_CityPickerSheet> createState() => _CityPickerSheetState();
}

class _CityPickerSheetState extends State<_CityPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final filtered = widget.cities
        .where((c) =>
            _query.isEmpty ||
            c.name.toLowerCase().contains(_query.toLowerCase()))
        .toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.6,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: TextField(
                autofocus: true,
                style: TextStyle(color: context.enclavd.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Search city',
                  hintStyle: TextStyle(color: context.enclavd.textSecondary),
                  prefixIcon: FieldIcon(FontAwesomeIcons.magnifyingGlass,
                      size: 14, color: context.enclavd.textSecondary),
                  filled: true,
                  fillColor: context.enclavd.cardSecondary,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: context.enclavd.border),
                  ),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text('No matches found',
                          style:
                              TextStyle(color: context.enclavd.textSecondary)))
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, i) {
                        final c = filtered[i];
                        return ListTile(
                          dense: true,
                          title: Text(c.name,
                              style: const TextStyle(fontSize: 14)),
                          onTap: () => Navigator.of(context).pop(c),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PrivacyCheck extends StatelessWidget {
  const _PrivacyCheck({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(8),
      child: Row(
        children: [
          Checkbox(
            value: value,
            onChanged: (v) => onChanged(v ?? false),
            activeColor: context.enclavd.primaryButton,
            side: BorderSide(color: context.enclavd.border),
            visualDensity: VisualDensity.compact,
          ),
          Expanded(
            child: Text(label,
                style: TextStyle(
                    color: context.enclavd.textPrimary, fontSize: 13.5)),
          ),
        ],
      ),
    );
  }
}
