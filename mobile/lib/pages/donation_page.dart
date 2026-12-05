/// The LV5 donation flow -- `webapp/app/box/DonationFlow.tsx`.
///
/// Two facts shape everything here, and they are the web's own:
///
///  * A donation row exists only once the user confirms, and
///    `donation.amount` is frozen at that moment. Anything already
///    confirmed renders its **own stored amount**; only the
///    not-yet-confirmed case may show today's `donationAmount`.
///  * The cap is one donation per *spirit* (`user_guardian`'s UNIQUE), so
///    「has this spirit been spent」 is answered by looking for a donation
///    with that `userGuardianId` -- not by any flag on the spirit.
library;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_error.dart';
import '../api/generated/api.dart';
import '../api/generated/models.dart';
import '../api/requests.dart';
import '../auth/auth_controller.dart';
import '../core/guardian_artwork.dart';
import '../core/number_format.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import '../widgets/app_shell.dart';
import '../widgets/spirit_art.dart';
import '../widgets/ui.dart';

/// What the backend's error codes mean to the user.
///
/// By code rather than by status: every one of these is a 409 or a 400, and
/// 「送出失敗」 for all of them would leave a user re-pressing a button that
/// can never succeed.
const _errorMessages = <String, String>{
  'GUARDIAN_NOT_MAX_LEVEL': '這隻精靈還沒達到 LV5。',
  'DONATION_ALREADY_CONFIRMED': '這隻精靈已經選過支持對象了。',
  'DONATION_CATEGORY_REQUIRED': '請先選擇一個公益類別。',
  'DONATION_CATEGORY_INACTIVE': '這個公益類別目前沒有開放，請改選其他類別。',
  'DONATION_CATEGORY_INVALID': '這隻精靈不能支持這個類別。',
  'ORGANIZATION_INACTIVE': '這個組織目前沒有開放指定，請改選其他組織。',
  'ORGANIZATION_CATEGORY_MISMATCH': '這個組織不屬於所選的公益類別，請重新選擇。',
};

String _describeError(Object error, String fallback) {
  if (error is ApiError) {
    final code = error.code;
    if (code != null && _errorMessages.containsKey(code)) {
      return _errorMessages[code]!;
    }
    if (error.status == 404) return '找不到這隻精靈。';
  }
  return fallback;
}

/// Every donation the signed-in user has made, keyed by spirit.
///
/// One request for the whole set rather than one per spirit: the entry panel
/// and this flow both have to answer 「has this one been spent」 before they
/// know what to show, and a user cannot have more donations than they have
/// species, so one page is the whole set.
class _OwnDonations {
  const _OwnDonations({required this.byGuardian, required this.donationAmount});

  final Map<int, Donation> byGuardian;

  /// Today's amount, for a donation **not yet made**. Never rendered in
  /// place of a stored `donation.amount`.
  final int donationAmount;
}

Future<_OwnDonations> _loadOwnDonations(CastorApi api) async {
  final res = await api.getApiDonation(query: {'limit': 100});
  return _OwnDonations(
    byGuardian: {for (final row in res.data) row.userGuardianId: row},
    donationAmount: res.donationAmount,
  );
}

/// The first element, or null.
///
/// `package:collection`'s `firstOrNull` would do this, but it is not a
/// direct dependency of this package and adding one for four lookups is not
/// a trade worth making.
T? _firstOrNull<T>(Iterable<T> items) {
  for (final item in items) {
    return item;
  }
  return null;
}

String _batchStatus(DonationBatch2? batch) => batch == null
    ? '等待撥款'
    : batch.published
    ? '已完成撥款'
    : '已撥款，捐款資料準備中';

// ---------------------------------------------------------------------------
// The panel inside the box
// ---------------------------------------------------------------------------

/// The LV5 panel inside 精靈養成: either an invitation to choose, or the
/// record of what was already chosen.
///
/// **No celebration modal here.** The web opens one, once per spirit, kept
/// in `localStorage` -- because on the web this panel is commonly mounted by
/// a fresh page load, after the invest that reached LV5 happened in a
/// previous document. In the app the box is a live widget: the invest that
/// reaches LV5 shows its own 升級 dialog in the same frame, so a second
/// modal would open on top of the first one and the stored 「已慶祝」 flag
/// would exist only to stop that.
class DonationEntry extends StatefulWidget {
  const DonationEntry({super.key, required this.guardian});

  final Guardian guardian;

  @override
  State<DonationEntry> createState() => _DonationEntryState();
}

class _DonationEntryState extends State<DonationEntry> {
  _OwnDonations? _donations;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<AuthController>().api;
    try {
      final donations = await _loadOwnDonations(api);
      if (mounted) setState(() => _donations = donations);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _open(String step) => context.go(
    '${Routes.boxDonation}?guardianId=${widget.guardian.id}&step=$step',
  );

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return NoticeBox(
        tone: NoticeTone.warning,
        title: '暫時無法取得公益支持狀態',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x2,
          children: [
            const Text(
              '請稍後下拉重新整理。你的選擇機會不會消失。',
              style: TextStyle(
                fontSize: SpiritText.small,
                height: SpiritText.leadingRelaxed,
                color: SpiritColors.goldInk,
              ),
            ),
            SpiritButton(
              label: '重試',
              variant: SpiritButtonVariant.secondary,
              size: SpiritButtonSize.sm,
              onPressed: () {
                setState(() => _failed = false);
                _load();
              },
            ),
          ],
        ),
      );
    }

    final donations = _donations;
    if (donations == null) {
      return Text('載入公益支持狀態…', style: Theme.of(context).textTheme.bodySmall);
    }

    final donation = donations.byGuardian[widget.guardian.id];
    if (donation == null) {
      return NoticeBox(
        tone: NoticeTone.success,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x2,
          children: [
            const SpiritBadge('LV5 滿級', tone: SpiritBadgeTone.complete),
            Text(
              '滿級達成！讓這份陪伴延續下去',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              '你已完成這隻精靈的養成，可以選擇一個公益組織，'
              '由平台營運者個人捐出 NT\$${formatNumber(donations.donationAmount)}。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                height: SpiritText.leadingRelaxed,
              ),
            ),
            SpiritButton(
              label: '選擇支持對象',
              icon: Icons.volunteer_activism,
              onPressed: () => _open('choose'),
            ),
          ],
        ),
      );
    }

    return NoticeBox(
      tone: NoticeTone.success,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x2,
        children: [
          SpiritBadge(
            _batchStatus(donation.batch),
            tone: SpiritBadgeTone.complete,
          ),
          Text(
            '已選擇支持${donation.organization.name}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          SpiritButton(
            label: '查看支持紀錄',
            variant: SpiritButtonVariant.secondary,
            onPressed: () => _open('record'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The flow
// ---------------------------------------------------------------------------

/// Which screen of the flow is showing.
///
/// `locked`, `complete` and `record` are not navigated to -- they are
/// conclusions drawn from the spirit and from whether a donation exists, the
/// way the web draws them. Only [_Stage] is state a tap can change.
enum _Step { locked, choose, confirm, complete, record }

/// The part of the step the user controls.
///
/// The web keeps this in the query string and pushes between the two, so its
/// back button steps `confirm` → `choose`. Here it is local state and the
/// confirm screen carries an explicit 返回修改 button, which leaves the
/// system back gesture meaning 「leave the flow」 from every screen -- the
/// behaviour a phone user expects, and the one the web gets only by
/// `router.replace` after a successful confirm.
enum _Stage { choose, confirm, complete }

class DonationPage extends StatefulWidget {
  const DonationPage({super.key, this.guardianId, this.step});

  /// From the query string, as the web reads it. Null when it is missing or
  /// not a positive integer.
  final int? guardianId;

  final String? step;

  @override
  State<DonationPage> createState() => _DonationPageState();
}

class _DonationPageState extends State<DonationPage> {
  Guardian? _guardian;
  List<CharityCategoryRow> _categories = const [];
  _OwnDonations? _donations;

  bool _ready = false;
  bool _donationsFailed = false;
  String? _loadError;

  late _Stage _stage = switch (widget.step) {
    // `confirm` resolves to choose until something is selected, exactly as
    // the web's `requestedStep === 'confirm' && draftId !== null` does: a
    // link to the confirm screen carries no draft.
    'complete' => _Stage.complete,
    'confirm' => _Stage.confirm,
    _ => _Stage.choose,
  };

  /// Which category the organisation list is drawn from.
  ///
  /// For an ordinary spirit this is fixed by its species; for one tied to no
  /// category it is the user's pick, and null until they make one.
  int? _chosenCategoryId;

  /// Null means 「loading」, an empty list means 「this category has none」.
  List<CharityOrganization>? _organizations;

  /// Which organisation request is current, so a slower answer for a
  /// category the user has already moved off cannot overwrite a newer one.
  int _organizationRequest = 0;

  int? _draftId;
  int? _expandedId;

  bool _submitting = false;
  String? _submitError;

  /// Set when the platform picked instead of the user, so the action bar can
  /// say so. Cleared the moment they touch a card themselves -- a suggestion
  /// they have since overridden must stop claiming credit.
  bool _suggested = false;
  bool _suggesting = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    if (widget.guardianId == null) {
      // No spirit named: there is nothing for this screen to be about.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.go(Routes.box);
      });
      return;
    }
    final api = context.read<AuthController>().api;
    try {
      final results = await Future.wait([
        api.getApiGuardian(),
        api.getApiCharityCategory(query: {'limit': 100}),
      ]);
      if (!mounted) return;
      final guardians = (results[0] as GetApiGuardianResponse).data;
      final categories = (results[1] as GetApiCharityCategoryResponse).data;
      final found = _firstOrNull(
        guardians.where((row) => row.id == widget.guardianId),
      );
      setState(() {
        _guardian = found;
        _categories = categories;
      });
      final category = found?.category;
      if (category != null) await _selectCategory(category.id);
    } catch (_) {
      if (mounted) setState(() => _loadError = '無法載入資料，請稍後再試。');
    } finally {
      if (mounted) setState(() => _ready = true);
    }
    await _loadDonations();
  }

  Future<void> _loadDonations() async {
    final api = context.read<AuthController>().api;
    try {
      final donations = await _loadOwnDonations(api);
      if (mounted) {
        setState(() {
          _donations = donations;
          _donationsFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _donationsFailed = true);
    }
  }

  /// Picks the category whose organisations are offered, and loads them.
  ///
  /// For a VIP spirit this runs every time the picker moves, and the draft
  /// is cleared with it: an organisation from the previous category is not a
  /// legal choice in this one, and `POST /api/donation` answers
  /// `ORGANIZATION_CATEGORY_MISMATCH` for it.
  Future<void> _selectCategory(int id) async {
    final token = ++_organizationRequest;
    setState(() {
      _chosenCategoryId = id;
      _organizations = null;
      _draftId = null;
      _expandedId = null;
      _suggested = false;
    });
    final api = context.read<AuthController>().api;
    try {
      final res = await api.getApiCharityOrganization(
        query: {
          'categoryId': id,
          // Only organisations still accepting donations: an inactive one is
          // refused by POST /api/donation, so offering it would be a dead
          // end.
          'isActive': true,
          'limit': 100,
        },
      );
      if (!mounted || token != _organizationRequest) return;
      setState(() => _organizations = res.data);
    } catch (_) {
      if (!mounted || token != _organizationRequest) return;
      setState(() => _loadError = '無法載入公益組織列表。');
    }
  }

  List<CharityCategoryRow> get _activeCategories =>
      _categories.where((category) => category.isActive).toList();

  Donation? get _donation => _donations?.byGuardian[widget.guardianId];

  CharityOrganization? get _draft => _firstOrNull(
    (_organizations ?? const <CharityOrganization>[]).where(
      (item) => item.id == _draftId,
    ),
  );

  _Step get _step {
    if (_donation != null) {
      return _stage == _Stage.complete ? _Step.complete : _Step.record;
    }
    // `nextLevelXp == null` is what 「maxed」 means on the wire: there is no
    // `level >= 5` check here, because the number of levels is the
    // backend's threshold table and not a constant this screen should own.
    if (_guardian?.nextLevelXp != null) return _Step.locked;
    if (_stage == _Stage.confirm && _draftId != null) return _Step.confirm;
    return _Step.choose;
  }

  void _pick(int id) => setState(() {
    _draftId = id;
    _suggested = false;
  });

  /// Picks on the user's behalf, for someone with no preference of their own.
  ///
  /// Asks the backend rather than choosing locally: the rule is
  /// 「least-supported so far」, which needs donation totals this client does
  /// not have -- and keeping the rule in one place is what lets the public
  /// page explain it.
  ///
  /// This only fills the selection in. The confirm screen still names the
  /// organisation and the user still presses the button, because the
  /// donation record and the public page both carry that name.
  Future<void> _chooseForMe() async {
    final categoryId = _chosenCategoryId;
    if (categoryId == null || _suggesting) return;
    setState(() {
      _suggesting = true;
      _submitError = null;
    });
    final api = context.read<AuthController>().api;
    try {
      final picked = await api.getApiCharityOrganizationSuggest(
        query: {'categoryId': categoryId},
      );
      if (!mounted) return;
      setState(() {
        _draftId = picked.id;
        _suggested = true;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _submitError = '暫時無法為你挑選，請直接從上面選一個。');
      }
    } finally {
      if (mounted) setState(() => _suggesting = false);
    }
  }

  Future<void> _confirm() async {
    final organizationId = _draftId;
    final guardianId = widget.guardianId;
    if (organizationId == null || guardianId == null || _submitting) return;
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    final api = context.read<AuthController>().api;
    try {
      await api.postApiDonation(
        body: donationBody(
          userGuardianId: guardianId,
          organizationId: organizationId,
          // Sent only when the spirit has no category of its own. For any
          // other spirit the only legal value is its own, so omitting it
          // keeps this client from having to be right about it.
          categoryId: _guardian?.category == null ? _chosenCategoryId : null,
        ),
      );
      // Re-read rather than trusting the response body for the record: the
      // list is what every later screen reads, and the donation now has to
      // be in it or the flow would fall back to 選擇 with the choice
      // already spent.
      await _loadDonations();
      if (mounted) setState(() => _stage = _Stage.complete);
    } catch (error) {
      if (mounted) {
        setState(() => _submitError = _describeError(error, '送出失敗，請稍後再試。'));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) => AppShell(
    child: AuthGuard(child: PageBody(child: _body(context))),
  );

  Widget _body(BuildContext context) {
    if (!_ready || (_donations == null && !_donationsFailed)) {
      return const LoadingState();
    }

    if (_loadError != null || _donationsFailed) {
      return _Centered(
        title: '暫時無法載入',
        message: _loadError ?? '無法取得你的公益支持紀錄，請稍後再試。',
      );
    }

    final guardian = _guardian;
    if (guardian == null) {
      return const _Centered(title: '找不到這隻精靈', message: '可能是連結有誤，或這隻精靈不屬於你。');
    }

    final categoryName =
        guardian.category?.name ??
        _firstOrNull(
          _activeCategories.where((item) => item.id == _chosenCategoryId),
        )?.name ??
        '尚未選擇類別';

    return switch (_step) {
      _Step.locked => const _Centered(
        title: '尚未取得支持選擇機會',
        message: '精靈達到 LV5 滿級後，才會取得一次公益支持對象的選擇機會。',
      ),
      _Step.choose => _choose(context, guardian, categoryName),
      _Step.confirm => _confirmScreen(context, guardian, categoryName),
      _Step.complete => _complete(context),
      _Step.record => _record(context, guardian),
    };
  }

  // ----- 選擇 --------------------------------------------------------------

  Widget _choose(BuildContext context, Guardian guardian, String categoryName) {
    final organizations = _organizations;
    final draft = _draft;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        const _BackToBox(),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpiritSpace.x2,
          children: [
            Text('選擇支持的公益組織', style: Theme.of(context).textTheme.headlineSmall),
            Text(
              // Today's amount, and only here: nothing has been confirmed
              // yet, so there is no frozen figure to prefer.
              '本次由平台營運者個人捐出 '
              'NT\$${formatNumber(_donations?.donationAmount ?? 0)}，你不需要付款。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                height: SpiritText.leadingRelaxed,
              ),
            ),
          ],
        ),
        _SpiritSummary(
          guardian: guardian,
          categoryName: categoryName,
          // The picker appears only for a spirit tied to no category: every
          // other spirit has exactly one legal value, and offering a choice
          // the backend would reject is worse than showing none.
          categoryChoices: guardian.category == null ? _activeCategories : null,
          onCategoryChange: _selectCategory,
        ),
        if (_chosenCategoryId == null)
          const _Panel(child: Text('請先從上方選擇一個公益類別。'))
        else if (organizations == null)
          const LoadingState()
        else if (organizations.isEmpty)
          _Centered(
            title: '這個類別目前沒有可指定的組織',
            message: guardian.category == null
                ? '請改選其他公益類別。'
                : '平台正在整理這個類別的名單，你的選擇機會會保留著，稍後再回來即可。',
          )
        else ...[
          Semantics(
            container: true,
            label: '公益組織',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: SpiritSpace.x3,
              children: [
                for (final item in organizations)
                  _OrganizationCard(
                    organization: item,
                    selected: _draftId == item.id,
                    expanded: _expandedId == item.id,
                    onTap: () => _pick(item.id),
                    onToggleExpand: () => setState(
                      () =>
                          _expandedId = _expandedId == item.id ? null : item.id,
                    ),
                  ),
              ],
            ),
          ),
          SpiritPanel(
            padding: const EdgeInsets.all(SpiritSpace.x4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: SpiritSpace.x3,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    draft == null
                        ? '請選擇一個公益組織，或讓平台幫你決定'
                        : _suggested
                        ? '平台為你選了：${draft.name}（目前累積支持最少的單位）'
                        : '已選擇：${draft.name}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                // Offered even once something is selected: the user may have
                // picked at random just to get past the screen, and this is
                // the honest version of that.
                SpiritButton(
                  label: '沒有特別想法，幫我決定',
                  loadingLabel: '挑選中…',
                  loading: _suggesting,
                  variant: SpiritButtonVariant.secondary,
                  onPressed: _chooseForMe,
                ),
                SpiritButton(
                  label: '下一步',
                  trailingIcon: Icons.arrow_forward,
                  onPressed: draft == null
                      ? null
                      : () => setState(() => _stage = _Stage.confirm),
                ),
              ],
            ),
          ),
          // The suggestion can fail, and its error belongs next to the
          // button that caused it rather than on the confirm screen the user
          // has not reached yet.
          if (_submitError != null) _Warning(_submitError!),
        ],
      ],
    );
  }

  // ----- 確認 --------------------------------------------------------------

  Widget _confirmScreen(
    BuildContext context,
    Guardian guardian,
    String categoryName,
  ) {
    final draft = _draft;
    if (draft == null) return const LoadingState();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        Text('確認支持的公益組織', style: Theme.of(context).textTheme.headlineSmall),
        SpiritPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpiritSpace.x4,
            children: [
              _SpiritLine(guardian: guardian, caption: categoryName),
              const Center(
                child: Icon(
                  Icons.volunteer_activism,
                  size: 32,
                  color: SpiritColors.coral,
                ),
              ),
              _Field(label: '支持的組織', value: draft.name),
              _Field(
                label: '捐款金額',
                value: 'NT\$${formatNumber(_donations?.donationAmount ?? 0)}',
              ),
              Text(
                '款項由平台營運者個人支付，你不需要付款。\n'
                '營運者會定期彙整撥款，完成後可在公開捐款頁查到這筆紀錄。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  height: SpiritText.leadingRelaxed,
                ),
              ),
              const _Warning('確認後將無法更換本次支持對象。'),
              if (_submitError != null) _Warning(_submitError!),
              SpiritButton(
                label: '確認支持這個組織',
                loadingLabel: '送出中…',
                loading: _submitting,
                onPressed: _confirm,
              ),
              SpiritButton(
                label: '返回修改',
                variant: SpiritButtonVariant.secondary,
                onPressed: _submitting
                    ? null
                    : () => setState(() => _stage = _Stage.choose),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ----- 完成 --------------------------------------------------------------

  Widget _complete(BuildContext context) {
    final donation = _donation;
    if (donation == null) {
      return const _Centered(title: '找不到這筆紀錄', message: '');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        SpiritPanel(
          child: Column(
            spacing: SpiritSpace.x4,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: const BoxDecoration(
                  color: SpiritColors.successSoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.check,
                  size: 30,
                  color: SpiritColors.successText,
                ),
              ),
              Text(
                '已收到你的支持選擇',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                // The stored amount, even one second after confirming: this
                // sentence is a record, and today's figure is not what it
                // records.
                '你已選擇支持${donation.organization.name}，'
                '平台營運者將個人捐出 NT\$${formatNumber(donation.amount)}。',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  height: SpiritText.leadingRelaxed,
                ),
              ),
              const SpiritBadge('等待撥款', tone: SpiritBadgeTone.growth),
              SpiritButton(
                label: '返回精靈養成',
                onPressed: () => context.go(Routes.box),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ----- 紀錄 --------------------------------------------------------------

  Widget _record(BuildContext context, Guardian guardian) {
    final donation = _donation!;
    final batch = donation.batch;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpiritSpace.x4,
      children: [
        const _BackToBox(),
        Text('公益支持紀錄', style: Theme.of(context).textTheme.headlineSmall),
        SpiritPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpiritSpace.x4,
            children: [
              _SpiritLine(guardian: guardian, caption: donation.category.name),
              _Field(
                label: '支持組織',
                child: _ExternalName(
                  name: donation.organization.name,
                  url: donation.organization.websiteUrl,
                ),
              ),
              // The stored amount, never today's constant: the figure is
              // frozen at confirmation and a later change must not rewrite
              // what this record says was promised.
              _Field(
                label: '捐款金額',
                value: 'NT\$${formatNumber(donation.amount)}',
              ),
              _Field(
                label: '選擇時間',
                value: formatTaiwanDateTime(donation.confirmedAt),
              ),
              _Field(label: '目前狀態', value: _batchStatus(batch)),
              if (batch != null)
                _Field(
                  label: '撥款日期',
                  value: formatTaiwanDate(batch.transferredAt),
                ),
              // Linked only once the batch is published: an unpublished
              // batch is absent from /impact, so the link would land on a
              // screen that does not mention it.
              _Field(
                label: '公益執行紀錄',
                child: batch?.published == true
                    ? SpiritButton(
                        label: '查看公開捐款紀錄',
                        variant: SpiritButtonVariant.quiet,
                        size: SpiritButtonSize.sm,
                        onPressed: () => context.go(Routes.impact),
                      )
                    : Text(
                        '將於撥款完成並上傳證明後提供',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
              ),
              SpiritButton(
                label: '返回精靈養成',
                onPressed: () => context.go(Routes.box),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Pieces
// ---------------------------------------------------------------------------

class _BackToBox extends StatelessWidget {
  const _BackToBox();

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: SpiritButton(
      label: '返回精靈養成',
      icon: Icons.chevron_left,
      variant: SpiritButtonVariant.quiet,
      size: SpiritButtonSize.sm,
      onPressed: () => context.go(Routes.box),
    ),
  );
}

/// The spirit at the head of the 選擇 screen, with its category.
class _SpiritSummary extends StatelessWidget {
  const _SpiritSummary({
    required this.guardian,
    required this.categoryName,
    required this.categoryChoices,
    required this.onCategoryChange,
  });

  final Guardian guardian;
  final String categoryName;

  /// Null leaves the category as a label: this spirit has only one legal
  /// value.
  final List<CharityCategoryRow>? categoryChoices;

  final ValueChanged<int> onCategoryChange;

  @override
  Widget build(BuildContext context) {
    final choices = categoryChoices;
    return SpiritPanel(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpiritSpace.x4,
        children: [
          SpiritImage(code: guardian.code, level: kMaxGuardianLevel, size: 96),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: SpiritSpace.x2,
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: SpiritBadge('LV5 滿級', tone: SpiritBadgeTone.complete),
                ),
                Text(
                  guardian.name,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (choices == null)
                  Text(
                    categoryName,
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                else
                  InputDecorator(
                    decoration: const InputDecoration(labelText: '選擇公益類別'),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<int>(
                        isExpanded: true,
                        value: _firstOrNull(
                          choices.where((item) => item.name == categoryName),
                        )?.id,
                        hint: const Text('請選擇'),
                        items: [
                          for (final item in choices)
                            DropdownMenuItem(
                              value: item.id,
                              child: Text(item.name),
                            ),
                        ],
                        onChanged: (id) {
                          if (id != null) onCategoryChange(id);
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The smaller spirit line the 確認 and 紀錄 screens share.
class _SpiritLine extends StatelessWidget {
  const _SpiritLine({required this.guardian, required this.caption});

  final Guardian guardian;
  final String caption;

  @override
  Widget build(BuildContext context) => Row(
    spacing: SpiritSpace.x3,
    children: [
      SpiritImage(code: guardian.code, level: kMaxGuardianLevel, size: 64),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(guardian.name, style: Theme.of(context).textTheme.titleMedium),
            Text(caption, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    ],
  );
}

class _OrganizationCard extends StatelessWidget {
  const _OrganizationCard({
    required this.organization,
    required this.selected,
    required this.expanded,
    required this.onTap,
    required this.onToggleExpand,
  });

  final CharityOrganization organization;
  final bool selected;
  final bool expanded;
  final VoidCallback onTap;
  final VoidCallback onToggleExpand;

  @override
  Widget build(BuildContext context) {
    final url = organization.websiteUrl;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      label: organization.name,
      child: SpiritCard(
        color: selected ? SpiritColors.goldSoft : SpiritColors.paper,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: SpiritSpace.x2,
          children: [
            Row(
              spacing: SpiritSpace.x3,
              children: [
                _Radio(selected: selected),
                Expanded(
                  child: Text(
                    organization.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            Text(
              organization.introduction,
              // Collapsed to three lines, as the web's
              // `.donation-org-description` clamps it. A foundation's blurb
              // is a paragraph or two, and a stack of them unclamped is a
              // screen the user has to scroll past rather than compare.
              maxLines: expanded ? null : 3,
              overflow: expanded ? null : TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                height: SpiritText.leadingRelaxed,
              ),
            ),
            Row(
              spacing: SpiritSpace.x3,
              children: [
                SpiritButton(
                  label: expanded ? '收合簡介' : '展開完整簡介',
                  trailingIcon: expanded
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                  variant: SpiritButtonVariant.quiet,
                  size: SpiritButtonSize.sm,
                  semanticLabel: expanded
                      ? '收合${organization.name}簡介'
                      : '展開${organization.name}完整簡介',
                  onPressed: onToggleExpand,
                ),
                if (url != null && url.isNotEmpty)
                  SpiritButton(
                    label: '了解更多',
                    trailingIcon: Icons.open_in_new,
                    variant: SpiritButtonVariant.quiet,
                    size: SpiritButtonSize.sm,
                    onPressed: () => launchUrl(
                      Uri.parse(url),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Radio extends StatelessWidget {
  const _Radio({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? SpiritColors.forest : SpiritColors.paper,
        border: Border.all(
          color: selected ? SpiritColors.forest : SpiritColors.line,
          width: 2,
        ),
      ),
      child: selected
          ? const Icon(Icons.check, size: 15, color: SpiritColors.onDark)
          : null,
    ),
  );
}

/// One labelled row of the 確認 and 紀錄 panels -- the web's `<dl>`.
class _Field extends StatelessWidget {
  const _Field({required this.label, this.value, this.child})
    : assert(
        value != null || child != null,
        'A field needs either a value or a child.',
      );

  final String label;
  final String? value;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: SpiritSpace.x1,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelSmall),
      child ??
          Text(
            value!,
            style: const TextStyle(
              fontSize: SpiritText.body,
              fontWeight: FontWeight.w600,
              color: SpiritColors.ink,
            ),
          ),
    ],
  );
}

class _ExternalName extends StatelessWidget {
  const _ExternalName({required this.name, required this.url});

  final String name;
  final String? url;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      fontSize: SpiritText.body,
      fontWeight: FontWeight.w600,
      color: SpiritColors.ink,
    );
    final target = url;
    if (target == null || target.isEmpty) return Text(name, style: style);
    return InkWell(
      onTap: () =>
          launchUrl(Uri.parse(target), mode: LaunchMode.externalApplication),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: SpiritSpace.x1,
        children: [
          Flexible(
            child: Text(name, style: style.copyWith(color: SpiritColors.teal)),
          ),
          const Icon(
            Icons.open_in_new,
            size: SpiritSizes.iconSm,
            color: SpiritColors.teal,
          ),
        ],
      ),
    );
  }
}

class _Warning extends StatelessWidget {
  const _Warning(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      message,
      style: const TextStyle(
        fontSize: SpiritText.small,
        fontWeight: FontWeight.w600,
        height: SpiritText.leadingRelaxed,
        color: SpiritColors.dangerText,
      ),
    ),
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SpiritPanel(
    child: DefaultTextStyle.merge(
      style: Theme.of(context).textTheme.bodySmall,
      textAlign: TextAlign.center,
      child: child,
    ),
  );
}

/// A dead end with a way back: every one of the web's
/// `.donation-centered-state` panels.
class _Centered extends StatelessWidget {
  const _Centered({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => SpiritPanel(
    child: Column(
      spacing: SpiritSpace.x4,
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        if (message.isNotEmpty)
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(height: SpiritText.leadingRelaxed),
          ),
        SpiritButton(label: '返回精靈養成', onPressed: () => context.go(Routes.box)),
      ],
    ),
  );
}
