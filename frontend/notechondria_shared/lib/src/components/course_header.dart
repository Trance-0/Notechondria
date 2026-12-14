import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

/// Course identity and actions above its notes. Modules come from the host
/// because the portal supports links into a particular course section.
class CourseHeader extends StatelessWidget {
  const CourseHeader({
    super.key,
    required this.course,
    this.onBack,
    this.actions = const [],
    this.modules,
  });

  final Map<String, dynamic> course;
  final VoidCallback? onBack;
  final List<Widget> actions;
  final Widget? modules;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final description = course['description']?.toString().trim() ?? '';
    final hue = (course['color_hue'] as num?)?.clamp(0, 359).toDouble();
    final accent = hue == null
        ? theme.colorScheme.primary
        : HSVColor.fromAHSV(
            1,
            hue,
            .62,
            theme.brightness == Brightness.dark ? .94 : .69,
          ).toColor();
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (onBack != null)
                IconButton(
                  tooltip: AppLocalizations.of(context).courseBackToResults,
                  onPressed: onBack,
                  icon: const BackButtonIcon(),
                ),
              Icon(Icons.collections_bookmark_outlined, color: accent),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    course['title']?.toString() ?? '',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(description, style: theme.textTheme.bodyLarge),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, children: actions),
          ],
          if (modules != null) ...[const SizedBox(height: 8), modules!],
        ],
      ),
    );
  }
}
