import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../startup/startup_log.dart';
import '../models/action_feedback.dart';
import 'auth_dialogs.dart' show FeedbackText;
import 'navigation.dart' show ConfirmWithDelayDialog;

typedef _SaveCourse = Future<ActionFeedback> Function(
    Map<String, dynamic> payload);
typedef _Transfer = Future<ActionFeedback> Function(
    Map<String, dynamic> course, String target);

Future<void> showCourseCreateDialog(
  BuildContext context,
  _SaveCourse onSubmit, {
  bool allowCoverImage = true,
}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _CourseForm(
        submit: onSubmit,
        allowCoverImage: allowCoverImage,
      ),
    );

Future<void> showCourseEditDialog(
  BuildContext context,
  Map<String, dynamic> course,
  Future<ActionFeedback> Function(
    Map<String, dynamic> course,
    Map<String, dynamic> payload,
  ) onSubmit, [
  _Transfer? onTransfer,
]) =>
    showDialog<void>(
      context: context,
      builder: (_) => _CourseForm(
        course: course,
        submit: (data) => onSubmit(course, data),
        transfer: onTransfer,
      ),
    );

class _CourseForm extends StatefulWidget {
  const _CourseForm({
    this.course,
    required this.submit,
    this.transfer,
    this.allowCoverImage = false,
  });
  final bool allowCoverImage;

  final Map<String, dynamic>? course;
  final _SaveCourse submit;
  final _Transfer? transfer;

  @override
  State<_CourseForm> createState() => _CourseFormState();
}

class _CourseFormState extends State<_CourseForm> {
  late String _title = widget.course?['title']?.toString() ?? '';
  late String _description = widget.course?['description']?.toString() ?? '';
  late double? _hue = (widget.course?['color_hue'] as num?)?.toDouble();
  String _recipient = '';
  String _cover = '';
  bool _busy = false;
  ActionFeedback? _feedback;

  String _words(String en, String zh) =>
      Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

  Future<void> _run(Future<ActionFeedback> Function() submit) async {
    setState(() {
      _busy = true;
      _feedback = null;
    });
    ActionFeedback result;
    try {
      result = await submit();
    } catch (error) {
      result =
          ActionFeedback(message: describeRequestFailure(error), isError: true);
    }
    if (!mounted) return;
    if (result.isError) {
      setState(() {
        _busy = false;
        _feedback = result;
      });
    } else {
      Navigator.pop(context);
    }
  }

  Future<void> _transfer() async {
    final target = _recipient.trim();
    final title = widget.course!['title'];
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmWithDelayDialog(
        title: _words('Transfer ownership?', '确认转让所有权？'),
        message: _words(
          'Transfer “$title” to $target? You will lose owner access. The GitHub connection will be cleared. Notes keep their original authors.',
          '将“$title”转让给 $target 后，你将失去所有者权限，GitHub 绑定也会移除。笔记作者保持不变。',
        ),
        confirmLabel: _words('Transfer', '转让'),
        delaySeconds: 3,
      ),
    );
    if (accepted == true && mounted)
      await _run(() => widget.transfer!(widget.course!, target));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final creating = widget.course == null;
    final hue = _hue?.clamp(0, 359).toDouble();
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        scrollable: true,
        title: Text(
          creating
              ? _words('Create course', '创建课程')
              : _words('Edit course', '编辑课程'),
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const Key('course-title'),
                initialValue: _title,
                enabled: !_busy,
                autofocus: creating,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: l10n.courseTitleLabel),
                onChanged: (value) => setState(() => _title = value),
              ),
              const SizedBox(height: 10),
              TextFormField(
                initialValue: _description,
                enabled: !_busy,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(
                  labelText: l10n.courseDescriptionLabel,
                ),
                onChanged: (value) => _description = value,
              ),
              if (widget.allowCoverImage)
                TextField(
                  enabled: !_busy,
                  decoration: InputDecoration(
                    labelText: _words('Cover image URL', '封面图片链接'),
                  ),
                  keyboardType: TextInputType.url,
                  onChanged: (value) => _cover = value.trim(),
                ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(_words('Custom colour', '自定义颜色')),
                value: hue != null,
                onChanged: _busy
                    ? null
                    : (enabled) => setState(() => _hue = enabled ? 200 : null),
              ),
              if (hue != null)
                Slider(
                  activeColor: HSVColor.fromAHSV(1, hue, .66, .76).toColor(),
                  max: 359,
                  value: hue,
                  onChanged: _busy ? null : (v) => setState(() => _hue = v),
                ),
              if (widget.transfer != null)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(_words('Transfer ownership', '转让所有权')),
                  children: [
                    TextField(
                      enabled: !_busy,
                      decoration: InputDecoration(
                        labelText: _words(
                          'Recipient username or email',
                          '收件人用户名或邮箱',
                        ),
                      ),
                      onChanged: (v) => setState(() => _recipient = v),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.swap_horiz),
                      onPressed:
                          _recipient.trim().isEmpty || _busy ? null : _transfer,
                      label: Text(_words('Review transfer', '确认转让')),
                    ),
                  ],
                ),
              if (_feedback != null) FeedbackText(feedback: _feedback!),
              if (_busy) const LinearProgressIndicator(),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: _busy || _title.trim().isEmpty
                ? null
                : () => _run(
                      () => widget.submit({
                        'title': _title.trim(),
                        'description': _description.trim(),
                        if (_cover.isNotEmpty) 'cover_image_url': _cover,
                        if (!creating || hue != null) 'color_hue': hue?.round(),
                      }),
                    ),
            child: Text(creating ? l10n.commonCreate : l10n.commonSave),
          ),
        ],
      ),
    );
  }
}
