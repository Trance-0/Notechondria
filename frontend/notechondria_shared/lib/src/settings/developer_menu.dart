import 'package:flutter/material.dart';

import '../components/copyable_feedback.dart';
import '../components/navigation.dart';
import '../l10n/app_localizations.dart';
import '../models/action_feedback.dart';

/// Settings entry shared by all three apps. Each host passes only the
/// capabilities available for the current account and storage mode.
class DeveloperMenu extends StatelessWidget {
  const DeveloperMenu({
    super.key,
    this.courseSyncBuilder,
    this.githubSyncCardBuilder,
    this.onImportAppleJournal,
    this.onRestoreTemplateCourses,
    this.onClearLegacyStorage,
    this.children = const [],
  });

  final Widget Function()? courseSyncBuilder;
  final Widget Function()? githubSyncCardBuilder;
  final Future<void> Function()? onImportAppleJournal;
  final Future<ActionFeedback> Function()? onRestoreTemplateCourses;
  final Future<ActionFeedback> Function()? onClearLegacyStorage;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (courseSyncBuilder == null &&
        onImportAppleJournal == null &&
        onRestoreTemplateCourses == null &&
        onClearLegacyStorage == null &&
        children.isEmpty) return const SizedBox.shrink();
    return ListTile(
      key: const Key('developer-menu'),
      leading: const Icon(Icons.science_outlined),
      title: Text(l10n.settingsDeveloperTitle),
      subtitle: Text(courseSyncBuilder == null
          ? l10n.settingsDeveloperSubtitle
          : l10n.settingsDeveloperCourseSubtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () =>
          Navigator.of(context).push(MaterialPageRoute<void>(builder: _page)),
    );
  }

  Widget _page(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsDeveloperTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (courseSyncBuilder != null) ...[
                  courseSyncBuilder!(),
                  if (githubSyncCardBuilder != null) githubSyncCardBuilder!(),
                ],
                if (onImportAppleJournal != null)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.auto_stories_outlined),
                      title: Text(l10n.settingsDevImportJournalTitle),
                      subtitle: Text(l10n.settingsDevImportJournalSubtitle),
                      onTap: onImportAppleJournal,
                    ),
                  ),
                ...children,
                if (onRestoreTemplateCourses != null)
                  _maintenance(
                    context,
                    Icons.history_outlined,
                    l10n.settingsDevRestoreTemplatesTitle,
                    l10n.settingsDevRestoreTemplatesSubtitle,
                    onRestoreTemplateCourses!,
                  ),
                if (onClearLegacyStorage != null)
                  _maintenance(
                    context,
                    Icons.cleaning_services_outlined,
                    l10n.settingsDevClearLegacyTitle,
                    l10n.settingsDevClearLegacySubtitle,
                    onClearLegacyStorage!,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _maintenance(
    BuildContext context,
    IconData icon,
    String title,
    String description,
    Future<ActionFeedback> Function() action,
  ) {
    return Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(description),
        onTap: () async {
          final accepted = await showDialog<bool>(
            context: context,
            builder: (_) => ConfirmWithDelayDialog(
              title: title,
              message: description,
              confirmLabel: AppLocalizations.of(context).commonOk,
              delaySeconds: 3,
            ),
          );
          if (accepted != true || !context.mounted) return;
          final result = await action();
          if (context.mounted) {
            showCopyableSnackBar(
              context,
              result.message,
              isError: result.isError,
            );
          }
        },
      ),
    );
  }
}
