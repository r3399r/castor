library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_error.dart';
import '../api/requests.dart';
import '../auth/auth_controller.dart';
import '../theme/tokens.dart';
import 'question_meta.dart';
import 'ui.dart';

/// 問題回報: one question, one report.
///
/// Ported from `webapp/components/QuestionReportButton.tsx`.
///
/// Lives next to the question rather than behind the contact form on
/// purpose. Here the client knows which question is being reported and the
/// server fills in its parent and subject, so a report costs the reporter
/// one sentence instead of a screenshot and a description of which question
/// they mean. The dialog is deliberately short for the same reason -- four
/// named reasons that need no typing, and free text only when nothing else
/// fits.
///
/// [_reported] is session-local and not read back from the server: there is
/// no endpoint listing the caller's own reports, because the button's state
/// is worth neither a request on every card nor a column in the reply
/// response. Restarting the app offers the button again, and the server
/// answers a genuine duplicate with `ALREADY_REPORTED` -- which this shows
/// as 已回報, the true answer either way.

/// The reasons a user can pick, in the order they appear.
///
/// The values are the server's zod enum (`QuestionReport.kind` in the
/// document). Adding one there and forgetting it here leaves it unoffered,
/// which is visible; offering one the server rejects would be a 400 the user
/// cannot act on.
const _kinds = <({String value, String label, String hint})>[
  (value: 'ANSWER', label: '答案有誤', hint: '標示的正確答案跟實際不符'),
  (value: 'CONTENT', label: '題目內容有誤', hint: '題幹、選項或附圖有錯字、缺漏或矛盾'),
  (value: 'EXPLANATION', label: '解析有誤', hint: '解析算錯、說不通，或跟答案互相矛盾'),
  (value: 'DISPLAY', label: '顯示異常', hint: '排版錯亂、公式或圖片沒顯示出來'),
  (value: 'OTHER', label: '其他', hint: '上面都不是，請在下面說明'),
];

const int _detailMax = 1000;

class QuestionReportButton extends StatefulWidget {
  const QuestionReportButton({
    super.key,
    required this.questionId,
    this.expand = false,
  });

  final int questionId;
  final bool expand;

  @override
  State<QuestionReportButton> createState() => _QuestionReportButtonState();
}

class _QuestionReportButtonState extends State<QuestionReportButton> {
  bool _reported = false;

  @override
  Widget build(BuildContext context) {
    // Stays on screen as a disabled control rather than disappearing: a
    // button that vanishes after being pressed reads as a glitch, and this
    // way the card still says that this question was reported.
    if (_reported) {
      return QuestionFootButton(
        label: '已回報',
        icon: Icons.flag_outlined,
        expand: widget.expand,
      );
    }
    return QuestionFootButton(
      label: '問題回報',
      icon: Icons.flag_outlined,
      expand: widget.expand,
      onPressed: () async {
        final reported = await showSpiritDialog<bool>(
          context: context,
          title: '問題回報',
          builder: (context) => _ReportForm(questionId: widget.questionId),
        );
        if (reported == true && mounted) setState(() => _reported = true);
      },
    );
  }
}

class _ReportForm extends StatefulWidget {
  const _ReportForm({required this.questionId});

  final int questionId;

  @override
  State<_ReportForm> createState() => _ReportFormState();
}

class _ReportFormState extends State<_ReportForm> {
  String _kind = 'ANSWER';
  final _detail = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _detail.dispose();
    super.dispose();
  }

  bool get _detailRequired => _kind == 'OTHER';
  bool get _detailMissing => _detailRequired && _detail.text.trim().isEmpty;

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    final api = context.read<AuthController>().api;
    try {
      await api.postApiQuestionReport(
        body: questionReportBody(
          questionId: widget.questionId,
          kind: _kind,
          detail: _detail.text,
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ApiError catch (error) {
      if (!mounted) return;
      // Each branch is a different thing for the user to do, which is why
      // they are separate messages rather than one failure notice. The
      // codes are the backend's (`src/routes/questionReport.ts`).
      if (error.code == 'ALREADY_REPORTED') {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _submitting = false;
        _error = switch (error) {
          ApiError(code: 'TOO_MANY_OPEN_REPORTS') =>
            '你已經有很多筆回報還在處理中，等我們處理完一部分後就可以再回報。',
          ApiError(status: 401) => '登入狀態已過期，請重新登入後再回報。',
          ApiError(status: 404) => '找不到這一題，它可能已經被移除了。',
          _ => '送出失敗，請稍後再試。',
        };
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = '送出失敗，請稍後再試。';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x4,
    children: [
      const Text(
        '這一題哪裡有問題？我們會逐筆看過。如果你知道正確答案或錯在哪裡，'
        '寫下來會讓我們改得更快，也更不容易改錯。',
        style: TextStyle(
          fontSize: SpiritText.small,
          height: SpiritText.leadingRelaxed,
          color: SpiritColors.inkSoft,
        ),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x2,
        children: [
          const Text(
            '問題類型',
            style: TextStyle(
              fontSize: SpiritText.label,
              fontWeight: FontWeight.w700,
              color: SpiritColors.ink,
            ),
          ),
          for (final kind in _kinds)
            _KindRow(
              label: kind.label,
              hint: kind.hint,
              selected: _kind == kind.value,
              onTap: _submitting
                  ? null
                  : () => setState(() => _kind = kind.value),
            ),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x2,
        children: [
          Text(
            '補充說明${_detailRequired ? '（選「其他」時必填）' : '（可不填）'}',
            style: const TextStyle(
              fontSize: SpiritText.label,
              fontWeight: FontWeight.w700,
              color: SpiritColors.ink,
            ),
          ),
          TextField(
            controller: _detail,
            enabled: !_submitting,
            maxLines: 3,
            minLines: 3,
            maxLength: _detailMax,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(hintText: '例如：答案應該是 B，因為…'),
          ),
        ],
      ),
      if (_error != null)
        NoticeBox(tone: NoticeTone.danger, child: Text(_error!)),
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        spacing: SpiritSpace.x2,
        children: [
          SpiritButton(
            label: '取消',
            variant: SpiritButtonVariant.secondary,
            onPressed: _submitting
                ? null
                : () => Navigator.of(context).pop(false),
          ),
          SpiritButton(
            label: '送出回報',
            loading: _submitting,
            loadingLabel: '送出中…',
            onPressed: _detailMissing ? null : _submit,
          ),
        ],
      ),
    ],
  );
}

class _KindRow extends StatelessWidget {
  const _KindRow({
    required this.label,
    required this.hint,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String hint;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    checked: selected,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(SpiritRadius.control),
      child: Container(
        padding: const EdgeInsets.all(SpiritSpace.x3),
        decoration: BoxDecoration(
          color: selected ? SpiritColors.infoSoft : SpiritColors.paper,
          borderRadius: BorderRadius.circular(SpiritRadius.control),
          border: Border.all(
            color: selected ? SpiritColors.teal : SpiritColors.line,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x3,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: SpiritSizes.iconMd,
              color: selected ? SpiritColors.teal : SpiritColors.disabled,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: SpiritText.small,
                      fontWeight: FontWeight.w700,
                      color: SpiritColors.ink,
                    ),
                  ),
                  Text(
                    hint,
                    style: const TextStyle(
                      fontSize: SpiritText.caption,
                      height: SpiritText.leadingNormal,
                      color: SpiritColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
