import 'package:flutter/material.dart';
import 'package:purevideo/core/services/settings_service.dart';
import 'package:purevideo/data/models/watch_profile.dart';
import 'package:purevideo/di/injection_container.dart';
import 'package:purevideo/presentation/global/widgets/purevideo_logo.dart';
import 'package:purevideo/presentation/global/widgets/tv_focusable.dart';
import 'package:purevideo/presentation/settings/widgets/settings_listenable.dart';

const String _editProfilesMenuValue = '__edit_profiles__';

class ProfileSwitcher extends StatefulWidget {
  final FocusNode? focusNode;
  final bool compact;

  const ProfileSwitcher({
    super.key,
    this.focusNode,
    this.compact = false,
  });

  @override
  State<ProfileSwitcher> createState() => _ProfileSwitcherState();
}

class _ProfileSwitcherState extends State<ProfileSwitcher> {
  final SettingsService _settings = getIt<SettingsService>();
  final GlobalKey _anchorKey = GlobalKey();

  Future<void> _openMenu() async {
    final anchorContext = _anchorKey.currentContext;
    if (anchorContext == null) return;

    final anchorObject = anchorContext.findRenderObject();
    final overlayObject = Overlay.of(context).context.findRenderObject();
    if (anchorObject is! RenderBox || overlayObject is! RenderBox) return;

    final anchorOrigin = anchorObject.localToGlobal(
      Offset.zero,
      ancestor: overlayObject,
    );
    final menuAnchor = Rect.fromLTWH(
      anchorOrigin.dx,
      anchorOrigin.dy + anchorObject.size.height,
      anchorObject.size.width,
      0,
    );
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        menuAnchor,
        Offset.zero & overlayObject.size,
      ),
      color: const Color(0xFF202024),
      surfaceTintColor: Colors.transparent,
      elevation: 18,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.white.withAlpha(32)),
      ),
      items: [
        for (final profile in _settings.getWatchProfiles())
          PopupMenuItem<String>(
            value: profile.id,
            height: 52,
            child: _ProfileMenuItem(
              profile: profile,
              isSelected: profile.id == _settings.activeWatchProfileId,
            ),
          ),
        const PopupMenuDivider(height: 1),
        const PopupMenuItem<String>(
          value: _editProfilesMenuValue,
          height: 48,
          child: Row(
            children: [
              Icon(Icons.edit_outlined, color: Colors.white70, size: 19),
              SizedBox(width: 12),
              Text('Zmień nazwy profili'),
            ],
          ),
        ),
      ],
    );

    if (!mounted || selected == null) return;
    if (selected == _editProfilesMenuValue) {
      await _editProfileNames();
      return;
    }
    await _settings.setActiveWatchProfile(selected);
  }

  Future<void> _editProfileNames() async {
    await showDialog<void>(
      context: context,
      builder: (context) => _EditProfileNamesDialog(
        profiles: _settings.getWatchProfiles(),
        onSave: (names) {
          for (final profile in _settings.getWatchProfiles()) {
            final name = names[profile.id];
            if (name != null) {
              _settings.setWatchProfileName(profile.id, name);
            }
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SettingsListenable(
      builder: (context, _, __) {
        final profile = _settings.activeWatchProfile;
        return TvFocusable(
          focusNode: widget.focusNode,
          borderRadius: BorderRadius.circular(999),
          focusScale: widget.compact ? 1.0 : 1.04,
          ensureVisibleOnFocus: false,
          onTap: _openMenu,
          child: Tooltip(
            message: profile.name,
            child: Container(
              key: _anchorKey,
              padding: widget.compact
                  ? const EdgeInsets.symmetric(horizontal: 4, vertical: 4)
                  : const EdgeInsets.fromLTRB(5, 4, 10, 4),
              decoration: BoxDecoration(
                color: widget.compact
                    ? Colors.transparent
                    : Colors.black.withAlpha(165),
                borderRadius: BorderRadius.circular(999),
                border: widget.compact
                    ? null
                    : Border.all(color: Colors.white.withAlpha(32)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [kPureVideoRed, Color(0xFF7D0008)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: widget.compact
                        ? Text(
                            profile.id,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          )
                        : const Icon(
                            Icons.person_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                  ),
                  if (!widget.compact) ...[
                    const SizedBox(width: 7),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 150),
                      child: Text(
                        profile.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 2),
                  const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: Colors.white70,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProfileMenuItem extends StatelessWidget {
  final WatchProfile profile;
  final bool isSelected;

  const _ProfileMenuItem({
    required this.profile,
    required this.isSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        CircleAvatar(
          radius: 15,
          backgroundColor: const Color(0xFFB50916),
          child: Text(
            profile.id,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                profile.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                '${profile.watchlist.length} pozycji na liście',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Colors.white54,
                    ),
              ),
            ],
          ),
        ),
        if (isSelected) ...[
          const SizedBox(width: 8),
          const Icon(Icons.check_rounded, color: Colors.white, size: 19),
        ],
      ],
    );
  }
}

class _EditProfileNamesDialog extends StatefulWidget {
  final List<WatchProfile> profiles;
  final ValueChanged<Map<String, String>> onSave;

  const _EditProfileNamesDialog({
    required this.profiles,
    required this.onSave,
  });

  @override
  State<_EditProfileNamesDialog> createState() => _EditProfileNamesDialogState();
}

class _EditProfileNamesDialogState extends State<_EditProfileNamesDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    _controllers = {
      for (final profile in widget.profiles)
        profile.id: TextEditingController(text: profile.name),
    };
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    widget.onSave({
      for (final entry in _controllers.entries)
        entry.key: entry.value.text.trim(),
    });
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Konta 1–4'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 480),
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final profile in widget.profiles)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextFormField(
                      controller: _controllers[profile.id],
                      maxLength: 24,
                      textInputAction: profile.id == widget.profiles.last.id
                          ? TextInputAction.done
                          : TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: 'Konto ${profile.id}',
                        counterText: '',
                        prefixIcon: const Icon(Icons.person_outline),
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Wpisz nazwę profilu';
                        }
                        return null;
                      },
                    ),
                  ),
                Text(
                  'Każde konto ma osobną kopię „Mojej listy” na tym urządzeniu.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Anuluj'),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('Zapisz'),
        ),
      ],
    );
  }
}
