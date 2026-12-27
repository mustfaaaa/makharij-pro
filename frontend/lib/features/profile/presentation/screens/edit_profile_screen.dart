import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../services/server_cache.dart';
import '../../../../services/service_locator.dart';
import '../../../../shared/widgets/buttons/primary_button.dart';
import '../../../../shared/widgets/feedback/app_snackbar.dart';
import '../../../../shared/widgets/inputs/custom_text_field.dart';
import '../../../../shared/widgets/loading/app_loading_indicator.dart';
import '../../../../shared/widgets/states/error_state_widget.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_spacing.dart';

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  bool _saving = false;
  bool _loaded = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final user = await Services.user.getCurrentUser().timeout(const Duration(seconds: 12));
      if (!mounted) return;
      _nameController.text = user.name;
      _emailController.text = user.email;
      setState(() => _loaded = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  void _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      AppSnackbar.show(context, 'Name cannot be empty', isError: true);
      return;
    }
    setState(() => _saving = true);
    try {
      await Services.user.updateName(name).timeout(const Duration(seconds: 10));
      ServerCache.invalidate();                        // Home greets by name
      if (!mounted) return;
      AppSnackbar.show(context, 'Profile updated');
    } on TimeoutException {
      if (!mounted) return;
      AppSnackbar.show(context, 'You seem to be offline. Your new name will be saved when you are connected.');
    } catch (_) {
      if (!mounted) return;
      AppSnackbar.show(context, 'Could not update your profile. Please try again.', isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Edit profile')),
      body: !_loaded
          ? (_failed
              ? ErrorStateWidget(
                  title: 'Your profile could not load',
                  message: 'Check your connection and try again.',
                  onRetry: _load,
                )
              : const AppLoadingIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.screenPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: CircleAvatar(
                      radius: 48,
                      backgroundColor: AppColors.primarySurface,
                      child: Icon(Icons.person, size: 48, color: AppColors.primaryDark),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  CustomTextField(label: 'Full name', controller: _nameController, prefixIcon: Icons.person_outline),
                  const SizedBox(height: AppSpacing.md),
                  CustomTextField(label: 'Email', controller: _emailController, prefixIcon: Icons.mail_outline, enabled: false),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Email is tied to your sign-in method and can\'t be changed here.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  PrimaryButton(label: 'Save changes', onPressed: _save, isLoading: _saving),
                ],
              ),
            ),
    );
  }
}
