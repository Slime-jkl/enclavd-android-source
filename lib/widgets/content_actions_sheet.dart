import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';

import '../api/reports_service.dart';
import '../theme/enclavd_theme.dart';
import 'ui/app_button.dart';
import 'ui/app_dialog.dart';
import 'ui/app_sheet.dart';

/// What the shared "..." menu offers on content that is not yours.
enum ContentAction { report, block, unblock }

/// Compact report/block menu used by comments, profiles and messages.
Future<ContentAction?> showContentActions(
  BuildContext context, {
  required String title,
  String? subtitle,
  bool canReport = true,
  bool canBlock = true,
  bool isBlocked = false,
}) {
  return showAppSheet<ContentAction>(
    context: context,
    title: title,
    subtitle: subtitle,
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (canReport)
          _ContentActionTile(
            icon: FontAwesomeIcons.flag,
            label: 'Report',
            color: sheetContext.enclavd.textPrimary,
            onTap: () => Navigator.of(sheetContext).pop(ContentAction.report),
          ),
        if (canBlock)
          _ContentActionTile(
            icon: FontAwesomeIcons.ban,
            label: isBlocked ? 'Unblock account' : 'Block account',
            color: isBlocked
                ? sheetContext.enclavd.link
                : sheetContext.enclavd.error,
            onTap: () => Navigator.of(sheetContext)
                .pop(isBlocked ? ContentAction.unblock : ContentAction.block),
          ),
        const SizedBox(height: 8),
      ],
    ),
  );
}

class _ContentActionTile extends StatelessWidget {
  const _ContentActionTile({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final FaIconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 15),
        child: Row(
          children: [
            FaIcon(icon, size: 15, color: color),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks before blocking a member. Returns true when confirmed.
Future<bool> confirmBlockUser(
  BuildContext context, {
  required String username,
  bool unblock = false,
}) async {
  var confirmed = false;
  await showAppDialog<void>(
    context: context,
    title: unblock ? 'Unblock @$username?' : 'Block @$username?',
    message: unblock
        ? 'You will see their posts and comments again, and messaging '
            'will be allowed in both directions.'
        : 'You will no longer see their posts or comments. They will not '
            'be able to message you, and you will not be able to message '
            'them.',
    cancelLabel: 'Cancel',
    confirmLabel: unblock ? 'Unblock' : 'Block',
    confirmVariant:
        unblock ? AppButtonVariant.primary : AppButtonVariant.danger,
    spreadActions: true,
    onConfirm: (_) {
      confirmed = true;
      return true;
    },
  );
  return confirmed;
}

/// Opens the report form for a specific piece of content. Returns true when
/// the report was submitted.
Future<bool> showReportContentSheet(
  BuildContext context, {
  required ReportsService reports,
  required String contentType, // post | comment | message | profile
  int? contentId,
  required int reportedUserId,
  String? snippet,
  String? title,
}) async {
  final result = await showAppSheet<bool>(
    context: context,
    title: title ?? 'Report content',
    subtitle:
        'Tell us what is wrong. Reports are private and reviewed by our team.',
    heightFactor: 0.8,
    builder: (_) => _ReportContentForm(
      reports: reports,
      contentType: contentType,
      contentId: contentId,
      reportedUserId: reportedUserId,
      snippet: snippet,
    ),
  );
  return result ?? false;
}

class _ReportContentForm extends StatefulWidget {
  const _ReportContentForm({
    required this.reports,
    required this.contentType,
    required this.contentId,
    required this.reportedUserId,
    required this.snippet,
  });

  final ReportsService reports;
  final String contentType;
  final int? contentId;
  final int reportedUserId;
  final String? snippet;

  @override
  State<_ReportContentForm> createState() => _ReportContentFormState();
}

class _ReportContentFormState extends State<_ReportContentForm> {
  static const _presets = <String>[
    'Harassment or bullying',
    'Spam or misleading',
    'Hate speech',
    'Nudity or sexual content',
    'Violence or threats',
    'False information',
  ];

  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Choose a reason or describe the problem.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.reports.create(
        type: 'Abuse / report user',
        content: text.length > 255 ? text.substring(0, 255) : text,
        reportedContentType: widget.contentType,
        reportedContentId: widget.contentId,
        reportedUserId: widget.reportedUserId,
        reportedContentSnippet: widget.snippet,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not send the report. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.enclavd;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in _presets)
                ActionChip(
                  label: Text(preset),
                  labelStyle: TextStyle(
                    color: palette.textPrimary,
                    fontSize: 12,
                  ),
                  backgroundColor: palette.card,
                  side: BorderSide(color: palette.border),
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _controller.text = preset;
                            _error = null;
                          }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            maxLength: 255,
            maxLines: 5,
            minLines: 3,
            enabled: !_busy,
            style: TextStyle(color: palette.textPrimary, fontSize: 14),
            decoration: InputDecoration(
              hintText: 'What is wrong with this?',
              hintStyle: TextStyle(color: palette.textSecondary),
              filled: true,
              fillColor: palette.card,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: palette.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: palette.border),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(
              _error!,
              style: TextStyle(color: palette.error, fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 8),
          AppButton(
            label: 'Submit report',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _submit,
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
