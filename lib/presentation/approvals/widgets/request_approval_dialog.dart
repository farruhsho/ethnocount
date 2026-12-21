import 'package:flutter/material.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/extensions/context_x.dart';
import 'package:ethnocount/domain/entities/approval_request.dart';
import 'package:ethnocount/domain/repositories/approval_repository.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';

import 'package:ethnocount/core/icons/app_icons.dart';

/// Универсальный диалог запроса согласования у директора.
///
/// Используется в местах, где accountant пытается выполнить деструктивную
/// или денежную операцию: вместо прямого вызова RPC мы отправляем заявку
/// в pending_approvals и показываем "Заявка отправлена".
class RequestApprovalDialog extends StatefulWidget {
  const RequestApprovalDialog({
    super.key,
    required this.action,
    required this.targetId,
    required this.summary,
    this.payload = const {},
  });

  /// Что будет сделано после одобрения.
  final ApprovalAction action;

  /// ID цели — перевод/клиент/счёт.
  final String targetId;

  /// Краткое описание для директора: "Удалить перевод ELX-2026-000010".
  final String summary;

  /// Параметры, которые approve_request передаст в нижележащий RPC.
  final Map<String, dynamic> payload;

  static Future<bool> show(
    BuildContext context, {
    required ApprovalAction action,
    required String targetId,
    required String summary,
    Map<String, dynamic> payload = const {},
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => RequestApprovalDialog(
        action: action,
        targetId: targetId,
        summary: summary,
        payload: payload,
      ),
    );
    return ok ?? false;
  }

  @override
  State<RequestApprovalDialog> createState() => _RequestApprovalDialogState();
}

class _RequestApprovalDialogState extends State<RequestApprovalDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reasonCtrl = TextEditingController();
  bool _submitting = false;
  Object? _error;

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final reason = _reasonCtrl.text.trim();
    setState(() {
      _error = null;
      _submitting = true;
    });
    final res = await sl<ApprovalRepository>().request(
      action: widget.action,
      targetId: widget.targetId,
      reason: reason,
      payload: widget.payload,
    );
    if (!mounted) return;
    res.fold(
      (f) => setState(() {
        _error = f;
        _submitting = false;
      }),
      (_) {
        Navigator.of(context).pop(true);
        context.showSuccessSnackBar(
          'Заявка отправлена директору на согласование',
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return FormShortcuts(
      onSubmit: _submit,
      onCancel: () {
        if (!_submitting) Navigator.of(context).pop(false);
      },
      autofocus: false,
      child: _buildDialog(context),
    );
  }

  Widget _buildDialog(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          const Icon(AppIcons.shield, size: 20),
          const SizedBox(width: 8),
          const Expanded(child: Text('Требуется согласование')),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.summary,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '${widget.action.label}: операция выполнится автоматически после одобрения директора.',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Form(
                key: _formKey,
                child: ReasonField(
                  controller: _reasonCtrl,
                  label: 'Причина *',
                  hint: 'Чтобы директор понимал контекст',
                  enabled: !_submitting,
                  autofocus: true,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.sm),
                FormErrorBanner(
                  error: _error,
                  title: 'Заявка не отправлена',
                  onRetry: _submit,
                  onDismiss: () => setState(() => _error = null),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting
              ? null
              : () => Navigator.of(context).pop(false),
          child: const Text('Отмена'),
        ),
        FilledButton.icon(
          onPressed: _submitting ? null : _submit,
          icon: _submitting
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(AppIcons.send, size: 16),
          label: const Text('Отправить'),
        ),
      ],
    );
  }
}
