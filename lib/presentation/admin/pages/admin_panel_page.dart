import 'dart:async';
import 'package:ethnocount/core/constants/field_limits.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/utils/balance_utils.dart';
import 'package:ethnocount/core/utils/currency_utils.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/extensions/context_x.dart';
import 'package:ethnocount/core/extensions/number_x.dart';
import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/domain/entities/user.dart';
import 'package:ethnocount/domain/repositories/branch_repository.dart';
import 'package:ethnocount/data/datasources/remote/user_remote_ds.dart';
import 'package:ethnocount/data/datasources/remote/branch_remote_ds.dart';
import 'package:ethnocount/data/datasources/remote/audit_remote_ds.dart';
import 'package:ethnocount/data/datasources/remote/ledger_remote_ds.dart';
import 'package:ethnocount/domain/entities/audit_log.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ethnocount/presentation/approvals/widgets/reason_confirm_dialog.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/branches/account_history.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';

import 'package:ethnocount/core/icons/app_icons.dart';
class AdminPanelPage extends StatefulWidget {
  const AdminPanelPage({super.key});

  @override
  State<AdminPanelPage> createState() => _AdminPanelPageState();
}

class _AdminPanelPageState extends State<AdminPanelPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  final _userDs = sl<UserRemoteDataSource>();
  final _branchRepo = sl<BranchRepository>();

  late final StreamSubscription<List<AppUser>> _userSub;
  late final StreamSubscription<List<Branch>> _branchSub;

  List<AppUser> _users = [];
  List<Branch> _branches = [];
  bool _loadingUsers = true;
  bool _loadingBranches = true;

  String _userSearch = '';

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 5, vsync: this);

    _userSub = _userDs.watchUsers().listen((users) {
      if (mounted) setState(() { _users = users; _loadingUsers = false; });
    });
    _branchSub = _branchRepo.watchBranches().listen((branches) {
      if (mounted) setState(() { _branches = branches; _loadingBranches = false; });
    });
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _userSub.cancel();
    _branchSub.cancel();
    super.dispose();
  }

  AppUser? get _currentUser {
    try { return context.read<AuthBloc>().state.user; } catch (_) { return null; }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final cs = context.colorScheme;
    final isMobile = !context.isDesktop;

    return Scaffold(
      floatingActionButton: isMobile
          ? FloatingActionButton.extended(
              onPressed: () => _showAddEntitySheet(context),
              icon: const Icon(AppIcons.add),
              label: const Text('Добавить'),
            )
          : null,
      body: Column(
        children: [
          // ─── Header ───
          Container(
            padding: EdgeInsets.fromLTRB(
              isMobile ? AppSpacing.md : AppSpacing.xxl,
              isMobile ? AppSpacing.sm : AppSpacing.lg,
              isMobile ? AppSpacing.md : AppSpacing.xxl,
              0,
            ),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
              border: Border(
                bottom: BorderSide(
                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: isMobile ? 36 : 44,
                      height: isMobile ? 36 : 44,
                      decoration: BoxDecoration(
                        gradient: AppColors.primaryGradient,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                      ),
                      child: Icon(AppIcons.admin_panel_settings,
                          color: Colors.white, size: isMobile ? 20 : 24),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isMobile ? 'Управление' : 'Панель управления',
                            style: (isMobile
                                    ? context.textTheme.titleLarge
                                    : context.textTheme.headlineSmall)
                                ?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.5,
                            ),
                          ),
                          Text(
                            isMobile
                                ? '${_users.length} сотрудн. • ${_branches.length} фил.'
                                : 'Creator: ${_currentUser?.displayName ?? "—"} • '
                                    '${_users.length} сотрудников • ${_branches.length} филиалов',
                            style: context.textTheme.bodySmall?.copyWith(
                              color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    if (!isMobile) ...[
                      if (_currentUser?.role == SystemRole.creator) ...[
                        _QuickActionButton(
                          icon: AppIcons.account_balance,
                          label: 'Аудит балансов',
                          color: AppColors.warning,
                          onTap: () => _showBalanceAuditDialog(context),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      _QuickActionButton(
                        icon: AppIcons.person_add,
                        label: 'Сотрудник',
                        color: AppColors.secondary,
                        onTap: () => _showCreateUserDialog(context),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      _QuickActionButton(
                        icon: AppIcons.add_business,
                        label: 'Филиал',
                        color: AppColors.primary,
                        onTap: () => _showCreateBranchDialog(context),
                      ),
                    ],
                  ],
                ),
                SizedBox(height: isMobile ? AppSpacing.sm : AppSpacing.lg),
                TabBar(
                  controller: _tabCtrl,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  indicatorSize: TabBarIndicatorSize.label,
                  labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  tabs: [
                    Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.dashboard, size: 18, color: cs.primary),
                          const SizedBox(width: 6),
                          const Text('Обзор системы'),
                        ],
                      ),
                    ),
                    Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(AppIcons.people_outline, size: 18),
                          const SizedBox(width: 6),
                          Text('Сотрудники (${_users.length})'),
                        ],
                      ),
                    ),
                    Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(AppIcons.business, size: 18),
                          const SizedBox(width: 6),
                          Text('Филиалы (${_branches.length})'),
                        ],
                      ),
                    ),
                    Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(AppIcons.security, size: 18),
                          const SizedBox(width: 6),
                          const Text('Матрица доступов'),
                        ],
                      ),
                    ),
                    Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(AppIcons.history, size: 18),
                          const SizedBox(width: 6),
                          const Text('Аудит'),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          // ─── Body ───
          Expanded(
            child: TabBarView(
              controller: _tabCtrl,
              children: [
                _OverviewTab(
                  users: _users,
                  branches: _branches,
                  loading: _loadingUsers || _loadingBranches,
                  onBranchTap: (branch) => _showAssignAccountantsDialog(context, branch),
                ),
                _UsersTab(
                  users: _visibleUsers(),
                  branches: _branches,
                  loading: _loadingUsers,
                  search: _userSearch,
                  onSearchChanged: (v) => setState(() => _userSearch = v),
                  onEdit: (u) => _showEditUserDialog(context, u),
                  onDelete: (u) => _confirmDeleteUser(context, u),
                  onCreate: () => _showCreateUserDialog(context),
                  viewerRole: _currentUser?.role,
                  viewerId: _currentUser?.id,
                ),
                _BranchesTab(
                  branches: _branches,
                  users: _users,
                  loading: _loadingBranches,
                  onAssignAccountants: (branch) => _showAssignAccountantsDialog(context, branch),
                  onEditBranch: (branch) => _showEditBranchDialog(context, branch),
                ),
                _AccessMatrixTab(users: _users, branches: _branches, loading: _loadingUsers || _loadingBranches),
                _AuditTab(users: _users, branches: _branches),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── Mobile "+" sheet: pick what to create ───

  void _showAddEntitySheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.sm,
            0,
            AppSpacing.sm,
            AppSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: AppColors.secondary,
                  child: Icon(AppIcons.person_add, color: Colors.white),
                ),
                title: const Text('Новый сотрудник'),
                subtitle: const Text('Бухгалтер с доступом к филиалам'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _showCreateUserDialog(context);
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: AppColors.primary,
                  child:
                      Icon(AppIcons.add_business, color: Colors.white),
                ),
                title: const Text('Новый филиал'),
                subtitle: const Text('Офис/точка со своими счетами'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _showCreateBranchDialog(context);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Dialogs ───

  void _showCreateUserDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => _CreateUserDialog(
        branches: _branches,
        onCreated: () {
          if (mounted) context.showSuccessSnackBar('Сотрудник создан');
        },
      ),
    );
  }

  void _showEditUserDialog(BuildContext context, AppUser user) {
    showDialog(
      context: context,
      builder: (_) => _EditUserDialog(
        user: user,
        branches: _branches,
        onUpdated: () {
          if (mounted) context.showSuccessSnackBar('Данные обновлены');
        },
      ),
    );
  }

  /// Director не видит creators / других директоров — фильтруем на клиенте
  /// (RLS делает то же самое серверно).
  List<AppUser> _visibleUsers() {
    final me = _currentUser;
    if (me?.role == SystemRole.director) {
      return _users
          .where((u) => u.id == me!.id || u.role == SystemRole.accountant)
          .toList();
    }
    return _users;
  }

  /// Удаление сотрудника — с обязательной причиной (F6). Причина уходит
  /// в `admin-delete-user` и пишется в журнал аудита. Сервер сам решает:
  /// без истории — удалить, с историей операций — деактивировать и
  /// заблокировать вход (записи сохраняются).
  Future<void> _confirmDeleteUser(BuildContext context, AppUser user) async {
    String? serverMessage;
    final reason = await showReasonConfirmDialog(
      context,
      title: 'Удалить сотрудника?',
      message: '${user.displayName} (${user.email})',
      consequences: const [
        'Войти в систему сотрудник больше не сможет',
        'Если у сотрудника есть операции — он будет деактивирован, '
            'история сохранится',
        'Если операций нет — учётная запись удаляется полностью',
      ],
      confirmLabel: 'Удалить',
      confirmIcon: AppIcons.delete_forever,
      destructive: true,
      reasonLabel: 'Причина удаления',
      quickReasons: const [
        'Увольнение',
        'Перевод в другой филиал',
        'Дубль учётной записи',
        'Компрометация пароля',
      ],
      errorTitle: 'Сотрудник не удалён',
      onConfirm: (reason) async {
        serverMessage = await _deleteUserWithReason(user.id, reason);
      },
    );
    if (reason == null || !context.mounted) return;
    context.showSuccessSnackBar(
      serverMessage == null || serverMessage!.isEmpty
          ? '${user.displayName} удалён'
          : '${user.displayName}: $serverMessage',
    );
  }

  /// `admin-delete-user` с причиной. `UserRemoteDataSource.deleteUser`
  /// причину не передаёт, поэтому вызываем функцию здесь и затем
  /// обновляем список сотрудников. Возвращает текст сервера (что сделано).
  Future<String?> _deleteUserWithReason(String userId, String reason) async {
    final ds = sl<UserRemoteDataSource>();
    FunctionResponse res;
    try {
      res = await Supabase.instance.client.functions.invoke(
        'admin-delete-user',
        body: {'userId': userId, 'reason': reason},
      );
    } on FunctionException catch (e) {
      final d = e.details;
      if (d is Map && d['error'] != null) {
        throw HumanError(
          message: d['error'].toString(),
          kind: HumanErrorKind.server,
          details: e.toString(),
        );
      }
      rethrow;
    }
    final data = res.data;
    if (res.status != 200 || data is! Map || data['success'] != true) {
      throw HumanError(
        message: (data is Map && data['error'] != null)
            ? data['error'].toString()
            : 'Не удалось удалить сотрудника.',
        kind: HumanErrorKind.server,
        details: 'admin-delete-user: HTTP ${res.status}',
      );
    }
    await ds.refreshUsers();
    return data['message']?.toString();
  }

  void _showEditBranchDialog(BuildContext context, Branch branch) {
    showDialog(
      context: context,
      builder: (_) => _EditBranchDialog(
        branch: branch,
        onUpdated: () {
          if (mounted) context.showSuccessSnackBar('Филиал обновлён');
        },
      ),
    );
  }

  void _showAssignAccountantsDialog(BuildContext context, Branch branch) {
    showDialog(
      context: context,
      builder: (_) => _AssignAccountantsDialog(
        branch: branch,
        users: _users,
        onUpdated: () {
          if (mounted) context.showSuccessSnackBar('Доступы обновлены');
        },
      ),
    );
  }

  void _showCreateBranchDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => _CreateBranchDialog(
        onCreated: () {
          if (mounted) context.showSuccessSnackBar('Филиал создан');
        },
      ),
    );
  }

  void _showBalanceAuditDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => const _BalanceAuditDialog(),
    );
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// TAB 1: System Overview
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

class _OverviewTab extends StatelessWidget {
  const _OverviewTab({
    required this.users,
    required this.branches,
    required this.loading,
    this.onBranchTap,
  });
  final List<AppUser> users;
  final List<Branch> branches;
  final bool loading;
  final ValueChanged<Branch>? onBranchTap;

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());

    final creators = users.where((u) => u.role == SystemRole.creator).length;
    final directors = users.where((u) => u.role == SystemRole.director).length;
    final accountants = users.where((u) => u.role == SystemRole.accountant).length;
    final activeUsers = users.where((u) => u.isActive).length;
    final blockedUsers = users.where((u) => !u.isActive).length;
    final activeBranches = branches.where((b) => b.isActive).length;

    final isDark = context.isDark;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // KPI Row
          Wrap(
            spacing: AppSpacing.lg,
            runSpacing: AppSpacing.lg,
            children: [
              _KpiCard(
                title: 'Всего сотрудников',
                value: '${users.length}',
                icon: AppIcons.people,
                color: AppColors.secondary,
                subtitle: '$activeUsers активных',
              ),
              _KpiCard(
                title: 'Creators',
                value: '$creators',
                icon: AppIcons.shield,
                color: Colors.purple,
                subtitle: 'Полные права',
              ),
              if (directors > 0)
                _KpiCard(
                  title: 'Директоры',
                  value: '$directors',
                  icon: AppIcons.supervisor_account,
                  color: Colors.orange,
                  subtitle: 'Управление бухгалтерами',
                ),
              _KpiCard(
                title: 'Бухгалтеры',
                value: '$accountants',
                icon: AppIcons.calculate,
                color: AppColors.primary,
                subtitle: 'Ограниченный доступ',
              ),
              _KpiCard(
                title: 'Филиалы',
                value: '$activeBranches',
                icon: AppIcons.business,
                color: AppColors.warning,
                subtitle: '${branches.length} всего',
              ),
              if (blockedUsers > 0)
                _KpiCard(
                  title: 'Заблокированы',
                  value: '$blockedUsers',
                  icon: AppIcons.block,
                  color: AppColors.error,
                  subtitle: 'Нет доступа',
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxxl),

          // Recent Users
          Text('Последние добавленные сотрудники',
            style: context.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.md),
          ...users.take(5).map((user) {
            final roleColor = _roleColor(user.role);
            return Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: AppSpacing.sm),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                side: BorderSide(
                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                ),
              ),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: roleColor.withValues(alpha: 0.1),
                  child: Text(
                    user.displayName.isNotEmpty ? user.displayName[0].toUpperCase() : '?',
                    style: TextStyle(color: roleColor, fontWeight: FontWeight.w700),
                  ),
                ),
                title: Text(user.displayName, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(user.email),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _RoleBadge(role: user.role),
                    const SizedBox(width: 8),
                    _StatusDot(isActive: user.isActive),
                  ],
                ),
              ),
            );
          }),

          const SizedBox(height: AppSpacing.xxxl),

          // Branches overview
          Text('Филиалы',
            style: context.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.md,
            children: branches.map((branch) {
              final assignedCount = users.where(
                (u) => u.role == SystemRole.accountant && u.assignedBranchIds.contains(branch.id),
              ).length;
              return _BranchChip(
                branch: branch,
                assignedCount: assignedCount,
                onTap: onBranchTap != null ? () => onBranchTap!(branch) : null,
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// TAB 2: Users Management
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

class _UsersTab extends StatelessWidget {
  const _UsersTab({
    required this.users,
    required this.branches,
    required this.loading,
    required this.search,
    required this.onSearchChanged,
    required this.onEdit,
    required this.onDelete,
    required this.onCreate,
    this.viewerRole,
    this.viewerId,
  });

  final List<AppUser> users;
  final List<Branch> branches;
  final bool loading;
  final String search;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<AppUser> onEdit;
  final ValueChanged<AppUser> onDelete;
  final VoidCallback onCreate;
  final SystemRole? viewerRole;
  final String? viewerId;

  bool _canDelete(AppUser user) {
    if (viewerId == null || user.id == viewerId) return false;
    if (user.email.toLowerCase() == 'farruh@gmail.com') return false;
    if (viewerRole == SystemRole.creator) return true;
    if (viewerRole == SystemRole.director) {
      return user.role == SystemRole.accountant;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());

    final isDark = context.isDark;
    final isMobile = !context.isDesktop;
    final filtered = search.isEmpty
        ? users
        : users.where((u) {
            final q = search.toLowerCase();
            return u.displayName.toLowerCase().contains(q) ||
                u.email.toLowerCase().contains(q);
          }).toList();

    final searchField = TextField(
      onChanged: onSearchChanged,
      decoration: InputDecoration(
        hintText: 'Поиск по имени или email...',
        prefixIcon: const Icon(AppIcons.search, size: 20),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        isDense: true,
      ),
    );

    if (isMobile) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.sm,
            ),
            child: searchField,
          ),
          Expanded(
            child: filtered.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(AppSpacing.xl),
                      child: Text('Сотрудники не найдены'),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      0,
                      AppSpacing.md,
                      80,
                    ),
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppSpacing.sm),
                    itemCount: filtered.length,
                    itemBuilder: (context, i) {
                      final user = filtered[i];
                      return _UserCard(
                        user: user,
                        branches: branches,
                        onEdit: () => onEdit(user),
                        onDelete:
                            _canDelete(user) ? () => onDelete(user) : null,
                      );
                    },
                  ),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: Column(
        children: [
          // Toolbar
          Row(
            children: [
              Expanded(child: searchField),
              const SizedBox(width: AppSpacing.md),
              FilledButton.icon(
                onPressed: onCreate,
                icon: const Icon(AppIcons.person_add, size: 18),
                label: const Text('Добавить'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          // Table
          Expanded(
            child: Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                side: BorderSide(
                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  // Table header
                  Container(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Row(
                      children: const [
                        SizedBox(width: 44),
                        Expanded(flex: 3, child: Text('Имя', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
                        Expanded(flex: 3, child: Text('Email', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
                        Expanded(flex: 2, child: Text('Роль', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
                        Expanded(flex: 2, child: Text('Филиалы', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
                        Expanded(flex: 1, child: Text('Статус', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
                        SizedBox(width: 48),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.separated(
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemCount: filtered.length,
                      itemBuilder: (context, i) {
                        final user = filtered[i];
                        return _UserRow(
                          user: user,
                          branches: branches,
                          onEdit: () => onEdit(user),
                          onDelete:
                              _canDelete(user) ? () => onDelete(user) : null,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Mobile-friendly employee card with avatar, role badge, branch names, status
/// and an edit affordance — replaces the desktop table row on small screens.
class _UserCard extends StatelessWidget {
  const _UserCard({
    required this.user,
    required this.branches,
    required this.onEdit,
    this.onDelete,
  });

  final AppUser user;
  final List<Branch> branches;
  final VoidCallback onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final roleColor =
        _roleColor(user.role);
    final secondary =
        isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;

    final branchNames = user.role.isAdminOrCreator
        ? 'Все филиалы'
        : user.assignedBranchIds
            .map((id) => branches
                .firstWhere(
                  (b) => b.id == id,
                  orElse: () => Branch(
                    id: id,
                    name: id,
                    code: '?',
                    baseCurrency: '',
                    createdAt: DateTime.now(),
                  ),
                )
                .name)
            .join(', ');

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        side: BorderSide(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: roleColor.withValues(alpha: 0.12),
                child: Text(
                  user.displayName.isNotEmpty
                      ? user.displayName[0].toUpperCase()
                      : '?',
                  style: TextStyle(
                    color: roleColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            user.displayName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        _StatusDot(isActive: user.isActive),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      user.email,
                      style: TextStyle(fontSize: 13, color: secondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        _RoleBadge(role: user.role),
                        const SizedBox(width: AppSpacing.sm),
                        Flexible(
                          child: Text(
                            branchNames.isEmpty ? '—' : branchNames,
                            style: TextStyle(fontSize: 12, color: secondary),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(AppIcons.edit, size: 20),
                onPressed: onEdit,
                tooltip: 'Редактировать',
              ),
              if (onDelete != null)
                IconButton(
                  icon: const Icon(AppIcons.delete_outline, size: 20),
                  color: Colors.red,
                  onPressed: onDelete,
                  tooltip: 'Удалить',
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UserRow extends StatelessWidget {
  const _UserRow({
    required this.user,
    required this.branches,
    required this.onEdit,
    this.onDelete,
  });
  final AppUser user;
  final List<Branch> branches;
  final VoidCallback onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final roleColor = _roleColor(user.role);
    final branchNames = user.role.isAdminOrCreator
        ? 'Все филиалы'
        : user.assignedBranchIds
            .map((id) => branches.firstWhere((b) => b.id == id, orElse: () => Branch(id: id, name: id, code: '?', baseCurrency: '', createdAt: DateTime.now())).name)
            .join(', ');

    return InkWell(
      onTap: onEdit,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: roleColor.withValues(alpha: 0.1),
              child: Text(
                user.displayName.isNotEmpty ? user.displayName[0].toUpperCase() : '?',
                style: TextStyle(color: roleColor, fontWeight: FontWeight.w700, fontSize: 14),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(user.displayName, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                ],
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(user.email, style: TextStyle(fontSize: 13, color: context.isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
            ),
            Expanded(flex: 2, child: _RoleBadge(role: user.role)),
            Expanded(
              flex: 2,
              child: Text(
                branchNames.isEmpty ? '—' : branchNames,
                style: const TextStyle(fontSize: 12),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            ),
            Expanded(flex: 1, child: _StatusDot(isActive: user.isActive)),
            SizedBox(
              width: onDelete != null ? 96 : 48,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(AppIcons.edit, size: 18),
                    onPressed: onEdit,
                    tooltip: 'Редактировать',
                  ),
                  if (onDelete != null)
                    IconButton(
                      icon: const Icon(AppIcons.delete_outline, size: 18),
                      color: Colors.red,
                      onPressed: onDelete,
                      tooltip: 'Удалить',
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// TAB 3: Branches Management
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

class _BranchesTab extends StatefulWidget {
  const _BranchesTab({
    required this.branches,
    required this.users,
    required this.loading,
    this.onAssignAccountants,
    this.onEditBranch,
  });
  final List<Branch> branches;
  final List<AppUser> users;
  final bool loading;
  final ValueChanged<Branch>? onAssignAccountants;
  final ValueChanged<Branch>? onEditBranch;

  @override
  State<_BranchesTab> createState() => _BranchesTabState();
}

class _BranchesTabState extends State<_BranchesTab> {
  String? _selectedBranchId;
  List<BranchAccount> _accounts = [];
  Map<String, double> _balances = {};
  StreamSubscription<List<BranchAccount>>? _accSub;
  StreamSubscription<Map<String, double>>? _balSub;

  void _selectBranch(Branch branch) {
    setState(() => _selectedBranchId = branch.id);
    _accSub?.cancel();
    _balSub?.cancel();
    _accSub = sl<BranchRepository>().watchBranchAccounts(branch.id).listen((accs) {
      if (mounted) setState(() => _accounts = accs);
    });
    _balSub = sl<LedgerRemoteDataSource>().watchBranchBalances(branch.id).listen((bals) {
      if (mounted) setState(() => _balances = bals);
    });
  }

  @override
  void dispose() {
    _accSub?.cancel();
    _balSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loading) return const Center(child: CircularProgressIndicator());

    final isDark = context.isDark;
    final selected = _selectedBranchId != null
        ? widget.branches.where((b) => b.id == _selectedBranchId).firstOrNull
        : null;

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Branch list
          SizedBox(
            width: 300,
            child: Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                side: BorderSide(color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(AppSpacing.md),
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    child: Row(
                      children: [
                        const Icon(AppIcons.business, size: 18),
                        const SizedBox(width: 8),
                        Text('Филиалы (${widget.branches.length})',
                          style: context.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(AppIcons.add, size: 20),
                          onPressed: () => _showCreateBranch(context),
                          tooltip: 'Добавить филиал',
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.separated(
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemCount: widget.branches.length,
                      itemBuilder: (context, i) {
                        final branch = widget.branches[i];
                        final isSelected = branch.id == _selectedBranchId;
                        return ListTile(
                          selected: isSelected,
                          selectedTileColor: AppColors.primary.withValues(alpha: 0.08),
                          leading: Container(
                            width: 36, height: 36,
                            decoration: BoxDecoration(
                              color: isSelected ? AppColors.primary : AppColors.primary.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Center(
                              child: Text(
                                branch.code.substring(0, branch.code.length.clamp(0, 2)),
                                style: TextStyle(
                                  fontSize: 11, fontWeight: FontWeight.w700,
                                  color: isSelected ? Colors.white : AppColors.primary,
                                ),
                              ),
                            ),
                          ),
                          title: Text(branch.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                          subtitle: Text(branch.baseCurrency, style: const TextStyle(fontSize: 12)),
                          trailing: Container(
                            width: 8, height: 8,
                            decoration: BoxDecoration(
                              color: branch.isActive ? Colors.green : Colors.red,
                              shape: BoxShape.circle,
                            ),
                          ),
                          onTap: () => _selectBranch(branch),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.lg),
          // Detail
          Expanded(
            child: selected != null
                ? _BranchDetailCard(
                    branch: selected,
                    accounts: _accounts,
                    balances: _balances,
                    onAssignAccountants: widget.onAssignAccountants,
                    onEditBranch: widget.onEditBranch,
                  )
                : Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                      side: BorderSide(color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.touch_app, size: 48,
                            color: isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary),
                          const SizedBox(height: 12),
                          Text('Выберите филиал из списка',
                            style: TextStyle(color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  void _showCreateBranch(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => _CreateBranchDialog(
        onCreated: () {
          if (mounted) context.showSuccessSnackBar('Филиал создан');
        },
      ),
    );
  }
}

class _BranchDetailCard extends StatelessWidget {
  const _BranchDetailCard({
    required this.branch,
    required this.accounts,
    required this.balances,
    this.onAssignAccountants,
    this.onEditBranch,
  });
  final Branch branch;
  final List<BranchAccount> accounts;
  final Map<String, double> balances;
  final ValueChanged<Branch>? onAssignAccountants;
  final ValueChanged<Branch>? onEditBranch;

  Map<String, double> get _balancesByCurrency =>
      balanceByCurrency(accounts, balances);

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        side: BorderSide(color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Wrap(
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                Container(
                  width: 52, height: 52,
                  decoration: BoxDecoration(
                    gradient: AppColors.primaryGradient,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Center(
                    child: Text(
                      branch.code.substring(0, branch.code.length.clamp(0, 3)),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      branch.name,
                      style: context.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        _InfoChip(label: 'Валюта: ${branch.baseCurrency}', icon: AppIcons.currency_exchange),
                        _InfoChip(label: '${accounts.length} счетов', icon: AppIcons.account_balance),
                      ],
                    ),
                  ],
                ),
                // Balance by currency
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: (_balancesByCurrency.values.fold(0.0, (a, b) => a + b) >= 0)
                        ? AppColors.primary.withValues(alpha: 0.08)
                        : AppColors.error.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                    border: Border.all(
                      color: (_balancesByCurrency.values.fold(0.0, (a, b) => a + b) >= 0)
                          ? AppColors.primary.withValues(alpha: 0.3)
                          : AppColors.error.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('Баланс по валютам',
                        style: TextStyle(fontSize: 10, color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 200),
                        child: Text(
                          CurrencyUtils.formatBalanceBreakdown(_balancesByCurrency),
                          style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w800,
                            color: (_balancesByCurrency.values.fold(0.0, (a, b) => a + b) >= 0) ? AppColors.primary : AppColors.error,
                          ),
                          textAlign: TextAlign.end,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onEditBranch != null)
                  OutlinedButton.icon(
                    onPressed: () => onEditBranch!(branch),
                    icon: const Icon(AppIcons.edit, size: 18),
                    label: const Text('Изменить'),
                  ),
                if (onAssignAccountants != null)
                  OutlinedButton.icon(
                    onPressed: () => onAssignAccountants!(branch),
                    icon: const Icon(AppIcons.manage_accounts, size: 18),
                    label: const Text('Доступ бухгалтерам'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _showAddAccountDialog(context, branch),
                  icon: const Icon(AppIcons.add, size: 18),
                  label: const Text('Добавить счёт'),
                ),
              ],
            ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const Divider(),
            const SizedBox(height: AppSpacing.md),
            Text('Счета', style: context.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: AppSpacing.sm),
            Expanded(
              child: accounts.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.account_balance_wallet, size: 40,
                            color: isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary),
                          const SizedBox(height: 8),
                          const Text('Нет счетов. Добавьте первый счёт.'),
                        ],
                      ),
                    )
                  : ListView.builder(
                      itemCount: accounts.length,
                      itemBuilder: (context, i) {
                        final acc = accounts[i];
                        final balance = balances[acc.id] ?? 0.0;
                        return _AccountTile(
                          account: acc,
                          balance: balance,
                          onAdjust: () => _showAdjustDialog(context, branch, acc, balance),
                          onEdit: () => _showEditAccountDialog(context, branch, acc),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddAccountDialog(BuildContext context, Branch branch) {
    showDialog(
      context: context,
      builder: (_) => _AddAccountDialog(
        branch: branch,
        onCreated: () {
          if (context.mounted) context.showSuccessSnackBar('Счёт добавлен');
        },
      ),
    );
  }

  void _showAdjustDialog(BuildContext context, Branch branch, BranchAccount account, double currentBalance) {
    showDialog(
      context: context,
      builder: (_) => _AdjustBalanceDialog(
        branch: branch,
        account: account,
        currentBalance: currentBalance,
        onDone: () {
          if (context.mounted) context.showSuccessSnackBar('Баланс обновлён');
        },
      ),
    );
  }

  void _showEditAccountDialog(BuildContext context, Branch branch, BranchAccount account) {
    showDialog(
      context: context,
      builder: (_) => _EditAccountDialog(
        account: account,
        branch: branch,
        onUpdated: () {
          if (context.mounted) context.showSuccessSnackBar('Счёт обновлён');
        },
      ),
    );
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({
    required this.account,
    required this.balance,
    required this.onAdjust,
    this.onEdit,
  });
  final BranchAccount account;
  final double balance;
  final VoidCallback onAdjust;
  final VoidCallback? onEdit;

  static const _typeColors = {
    AccountType.cash: Colors.green,
    AccountType.card: Colors.blue,
    AccountType.reserve: Colors.orange,
    AccountType.transit: Colors.purple,
  };

  @override
  Widget build(BuildContext context) {
    final color = _typeColors[account.type] ?? Colors.grey;
    final balColor = balance > 0 ? AppColors.primary : (balance < 0 ? AppColors.error : null);

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: AppSpacing.xs),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        side: BorderSide(color: color.withValues(alpha: 0.2)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Center(
                child: Text(account.type.icon, style: const TextStyle(fontSize: 18)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(account.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  Text('${account.type.displayName} • ${account.currency}',
                    style: TextStyle(fontSize: 11, color: context.isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                  if (account.type == AccountType.card && (account.cardLast4 != null || (account.bankName ?? '').isNotEmpty))
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if ((account.bankName ?? '').isNotEmpty) ...[
                            Icon(AppIcons.account_balance, size: 11,
                                color: context.isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary),
                            const SizedBox(width: 3),
                            Text(account.bankName!,
                                style: TextStyle(fontSize: 10, color: context.isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                            const SizedBox(width: 6),
                          ],
                          if (account.cardLast4 != null) ...[
                            Icon(AppIcons.credit_card, size: 11, color: color),
                            const SizedBox(width: 3),
                            Text('•••• ${account.cardLast4}',
                                style: TextStyle(fontSize: 10, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
            // Balance display
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: (balColor ?? Colors.grey).withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '${balance.toStringAsFixed(2)} ${account.currency}',
                style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w700,
                  color: balColor ?? (context.isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary),
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (onEdit != null)
              IconButton(
                icon: const Icon(AppIcons.edit, size: 20),
                tooltip: 'Изменить название счёта (Creator)',
                onPressed: onEdit,
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.secondary.withValues(alpha: 0.08),
                  foregroundColor: AppColors.secondary,
                ),
              ),
            IconButton(
              icon: const Icon(AppIcons.tune, size: 20),
              tooltip: 'Корректировка баланса',
              onPressed: onAdjust,
              style: IconButton.styleFrom(
                backgroundColor: AppColors.secondary.withValues(alpha: 0.08),
                foregroundColor: AppColors.secondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// TAB 4: Access Matrix
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

class _AccessMatrixTab extends StatefulWidget {
  const _AccessMatrixTab({required this.users, required this.branches, required this.loading});
  final List<AppUser> users;
  final List<Branch> branches;
  final bool loading;

  @override
  State<_AccessMatrixTab> createState() => _AccessMatrixTabState();
}

class _AccessMatrixTabState extends State<_AccessMatrixTab> {
  /// Локальная теневая копия `assigned_branch_ids` для оптимистичного UI:
  /// клик мгновенно перерисовывает галочку, а после ответа сервера значение
  /// либо подтверждается (приходит через realtime), либо откатывается.
  final Map<String, Set<String>> _shadow = {};
  final Set<String> _busy = {}; // user.id|branch.id keys, чтобы блокировать клики

  Set<String> _branchesFor(AppUser user) =>
      _shadow[user.id] ?? user.assignedBranchIds.toSet();

  @override
  Widget build(BuildContext context) {
    if (widget.loading) return const Center(child: CircularProgressIndicator());

    final isDark = context.isDark;
    final accountants = widget.users.where((u) => u.role == SystemRole.accountant).toList();
    final branches = widget.branches;

    if (branches.isEmpty || accountants.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.grid_view, size: 48,
              color: isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary),
            const SizedBox(height: 12),
            Text(
              branches.isEmpty
                  ? 'Создайте филиалы для управления доступами'
                  : 'Добавьте бухгалтеров для управления доступами',
              style: TextStyle(color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(AppIcons.grid_view, size: 20),
              const SizedBox(width: 8),
              Text('Матрица доступов', style: context.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(width: 12),
              Text(
                'Creators имеют доступ ко всем филиалам',
                style: TextStyle(fontSize: 12, color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Expanded(
            child: Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                side: BorderSide(color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
              ),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SingleChildScrollView(
                  child: DataTable(
                    columnSpacing: 16,
                    headingRowColor: WidgetStateProperty.all(
                      Theme.of(context).colorScheme.surfaceContainerHighest,
                    ),
                    columns: [
                      const DataColumn(label: Text('Сотрудник', style: TextStyle(fontWeight: FontWeight.w700))),
                      const DataColumn(label: Text('Роль', style: TextStyle(fontWeight: FontWeight.w700))),
                      ...branches.map((b) => DataColumn(
                        label: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(b.code, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11)),
                            Text(b.baseCurrency, style: const TextStyle(fontSize: 9)),
                          ],
                        ),
                      )),
                    ],
                    rows: accountants.map((user) {
                      return DataRow(cells: [
                        DataCell(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircleAvatar(
                              radius: 12,
                              backgroundColor: AppColors.primary.withValues(alpha: 0.1),
                              child: Text(user.displayName.isNotEmpty ? user.displayName[0] : '?',
                                style: TextStyle(fontSize: 10, color: AppColors.primary, fontWeight: FontWeight.w700)),
                            ),
                            const SizedBox(width: 8),
                            Text(user.displayName, style: const TextStyle(fontSize: 13)),
                          ],
                        )),
                        DataCell(_RoleBadge(role: user.role)),
                        ...branches.map((branch) {
                          final assigned = _branchesFor(user);
                          final hasAccess = assigned.contains(branch.id);
                          final key = '${user.id}|${branch.id}';
                          final busy = _busy.contains(key);
                          return DataCell(
                            _AccessToggle(
                              hasAccess: hasAccess,
                              busy: busy,
                              onToggle: busy
                                  ? null
                                  : () => _toggleAccess(
                                      context, user, branch, !hasAccess),
                            ),
                          );
                        }),
                      ]);
                    }).toList(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleAccess(
      BuildContext ctx, AppUser user, Branch branch, bool grant) async {
    final key = '${user.id}|${branch.id}';
    final current = _branchesFor(user);
    final next = Set<String>.from(current);
    if (grant) {
      next.add(branch.id);
    } else {
      next.remove(branch.id);
    }
    // Оптимистично перерисовываем
    setState(() {
      _shadow[user.id] = next;
      _busy.add(key);
    });
    final messenger = ScaffoldMessenger.of(ctx);
    final errorColor = Theme.of(ctx).colorScheme.error;
    final result = await sl<UserRemoteDataSource>()
        .updateUser(userId: user.id, assignedBranchIds: next.toList());
    if (!mounted) return;
    setState(() => _busy.remove(key));
    if (result['success'] == true) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            grant
                ? '${user.displayName} → ${branch.name}: доступ выдан'
                : '${user.displayName} → ${branch.name}: доступ убран',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      // Realtime обновит widget.users; после этого подтверждённое значение
      // совпадёт с тенью, и shadow можно удалить.
    } else {
      // Откат
      setState(() => _shadow[user.id] = current);
      messenger.showSnackBar(
        SnackBar(
          content: Text(result['error']?.toString() ?? 'Ошибка'),
          backgroundColor: errorColor,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  void didUpdateWidget(covariant _AccessMatrixTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Когда realtime принёс свежий список — сверяем с тенью и чистим её,
    // если сервер уже подтвердил наше значение.
    for (final user in widget.users) {
      final shadow = _shadow[user.id];
      if (shadow == null) continue;
      final actual = user.assignedBranchIds.toSet();
      if (shadow.length == actual.length && shadow.containsAll(actual)) {
        _shadow.remove(user.id);
      }
    }
  }
}

class _AccessToggle extends StatelessWidget {
  const _AccessToggle({required this.hasAccess, required this.onToggle, this.busy = false});
  final bool hasAccess;
  final VoidCallback? onToggle;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 36, height: 36,
        decoration: BoxDecoration(
          color: hasAccess ? AppColors.primary.withValues(alpha: 0.15) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: hasAccess ? AppColors.primary : Colors.grey.withValues(alpha: 0.3),
            width: 1.5,
          ),
        ),
        child: busy
            ? const Padding(
                padding: EdgeInsets.all(8),
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : hasAccess
                ? const Icon(AppIcons.check, color: AppColors.primary, size: 20)
                : Icon(AppIcons.close, color: Colors.grey.withValues(alpha: 0.4), size: 16),
      ),
    );
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// Shared Widgets
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

class _QuickActionButton extends StatelessWidget {
  const _QuickActionButton({required this.icon, required this.label, required this.color, required this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 18, color: color),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        side: BorderSide(color: color.withValues(alpha: 0.4)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
    );
  }
}

/// Диалог «Аудит и пересчёт балансов» (creator-only).
///
/// Дёргает RPC `admin_audit_balances` → показывает таблицу с разницей между
/// кэшем (account_balances) и фактом из ledger_entries. Кнопка
/// «Пересчитать всё» вызывает `admin_recompute_balances(NULL)`. Для отдельного
/// счёта есть тап-кнопка «Пересчитать» в строке.
///
/// Это решение проблемы «доступно: −10 000 000» — кэш бывает разъезжается
/// с журналом после legacy-миграций, и здесь Creator вручную выравнивает.
class _BalanceAuditDialog extends StatefulWidget {
  const _BalanceAuditDialog();

  @override
  State<_BalanceAuditDialog> createState() => _BalanceAuditDialogState();
}

class _BalanceAuditDialogState extends State<_BalanceAuditDialog> {
  final _ledger = sl<LedgerRemoteDataSource>();
  List<BalanceAuditRow> _rows = const [];
  bool _loading = true;
  bool _running = false;
  Object? _error;
  bool _showOnlyDiff = true;

  @override
  void initState() {
    super.initState();
    _runAudit();
  }

  Future<void> _runAudit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _ledger.auditBalances();
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _recomputeAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Пересчитать все балансы?'),
        content: const Text(
          'Все account_balances будут переписаны как SUM(credit − debit) из ledger_entries. '
          'Это безопасно — журнал является источником истины. Счета без записей в журнале пропускаются.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(AppIcons.refresh),
            label: const Text('Пересчитать'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _running = true);
    try {
      final updated = await _ledger.recomputeBalances();
      if (!mounted) return;
      context.showSuccessSnackBar('Пересчитано счетов: $updated');
      await _runAudit();
    } catch (e) {
      if (!mounted) return;
      context.showSnackBar(humanizeError(e), isError: true);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _recomputeOne(BalanceAuditRow row) async {
    setState(() => _running = true);
    try {
      await _ledger.recomputeBalances(accountId: row.accountId);
      if (!mounted) return;
      context.showSuccessSnackBar('Счёт «${row.accountName}» пересчитан');
      await _runAudit();
    } catch (e) {
      if (!mounted) return;
      context.showSnackBar(humanizeError(e), isError: true);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = _showOnlyDiff
        ? _rows.where((r) => r.diff.abs() > 0.005).toList()
        : _rows;
    final diffCount = _rows.where((r) => r.diff.abs() > 0.005).length;
    return Dialog(
      insetPadding: const EdgeInsets.all(AppSpacing.lg),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(AppIcons.account_balance,
                      size: 22, color: scheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'Аудит балансов',
                      style: context.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(AppIcons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Сравниваем кэш (account_balances) с журналом (ledger_entries). '
                'Расхождения → значит на счёте баг кэша; пересчёт это чинит.',
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _AuditChip(
                    icon: AppIcons.fact_check,
                    label: 'Всего счетов: ${_rows.length}',
                  ),
                  _AuditChip(
                    icon: AppIcons.warning_amber,
                    label: 'С расхождением: $diffCount',
                    accent: diffCount > 0 ? AppColors.warning : null,
                  ),
                  FilterChip(
                    selected: _showOnlyDiff,
                    onSelected: (v) =>
                        setState(() => _showOnlyDiff = v),
                    label: const Text('Только с расхождением'),
                  ),
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: _loading || _running ? null : _runAudit,
                    icon: const Icon(AppIcons.refresh, size: 16),
                    label: const Text('Обновить'),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  FilledButton.icon(
                    onPressed: _loading || _running || diffCount == 0
                        ? null
                        : _recomputeAll,
                    icon: _running
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(AppIcons.refresh, size: 16),
                    label: const Text('Пересчитать всё'),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                        ? Center(
                            child: ConstrainedBox(
                              constraints:
                                  const BoxConstraints(maxWidth: 520),
                              child: FormErrorBanner(
                                error: _error,
                                title: 'Аудит балансов не выполнен',
                                onRetry: _runAudit,
                              ),
                            ),
                          )
                        : visible.isEmpty
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(AppIcons.check_circle,
                                        size: 36,
                                        color: scheme.primary
                                            .withValues(alpha: 0.7)),
                                    const SizedBox(height: AppSpacing.sm),
                                    Text(
                                      _showOnlyDiff
                                          ? 'Все балансы сходятся с журналом.'
                                          : 'Нет данных.',
                                      style: TextStyle(
                                          color: scheme.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                              )
                            : ListView.separated(
                                itemCount: visible.length,
                                separatorBuilder: (_, _) => Divider(
                                  height: 1,
                                  color: scheme.outline.withValues(alpha: 0.12),
                                ),
                                itemBuilder: (_, i) => _AuditRowTile(
                                  row: visible[i],
                                  disabled: _running,
                                  onRecompute: () =>
                                      _recomputeOne(visible[i]),
                                ),
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AuditChip extends StatelessWidget {
  const _AuditChip({required this.icon, required this.label, this.accent});
  final IconData icon;
  final String label;
  final Color? accent;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = accent ?? scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _AuditRowTile extends StatelessWidget {
  const _AuditRowTile({
    required this.row,
    required this.disabled,
    required this.onRecompute,
  });
  final BalanceAuditRow row;
  final bool disabled;
  final VoidCallback onRecompute;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasDiff = row.diff.abs() > 0.005;
    final diffColor = hasDiff
        ? (row.diff > 0 ? AppColors.warning : scheme.error)
        : scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  row.accountName,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${row.currency} • ${row.ledgerRows} записей',
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          _NumberCell(
              label: 'Кэш', value: row.cached, currency: row.currency),
          _NumberCell(
              label: 'Журнал',
              value: row.computed,
              currency: row.currency),
          _NumberCell(
              label: 'Δ',
              value: row.diff,
              currency: row.currency,
              accent: diffColor,
              bold: hasDiff),
          const SizedBox(width: AppSpacing.sm),
          if (hasDiff)
            TextButton.icon(
              onPressed: disabled ? null : onRecompute,
              icon: const Icon(AppIcons.refresh, size: 14),
              label: const Text('Пересчитать'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Icon(AppIcons.check_circle,
                  size: 16, color: scheme.primary.withValues(alpha: 0.6)),
            ),
        ],
      ),
    );
  }
}

class _NumberCell extends StatelessWidget {
  const _NumberCell({
    required this.label,
    required this.value,
    required this.currency,
    this.accent,
    this.bold = false,
  });
  final String label;
  final double value;
  final String currency;
  final Color? accent;
  final bool bold;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 130,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value.formatCurrencyNoDecimals(),
            style: TextStyle(
              fontSize: 13,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: accent ?? scheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({required this.title, required this.value, required this.icon, required this.color, required this.subtitle});
  final String title;
  final String value;
  final IconData icon;
  final Color color;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      width: 200,
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : AppColors.lightCard,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: color),
              ),
              const Spacer(),
              Text(value, style: context.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, color: color)),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(title, style: context.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
          Text(subtitle, style: TextStyle(fontSize: 11, color: isDark ? AppColors.darkTextTertiary : AppColors.lightTextTertiary)),
        ],
      ),
    );
  }
}

SystemRole? _currentUserRole(BuildContext context) {
  try {
    return context.read<AuthBloc>().state.user?.role;
  } catch (_) {
    return null;
  }
}

/// Dropdown items for role pickers. Director / Creator items are visible only
/// when the viewer is a creator — director may only create accountants.
List<DropdownMenuItem<String>> _roleItems(SystemRole? viewerRole) {
  return [
    const DropdownMenuItem(
        value: 'accountant', child: Text('Бухгалтер (Accountant)')),
    if (viewerRole == SystemRole.creator) ...[
      const DropdownMenuItem(
          value: 'director', child: Text('Директор (Director)')),
      const DropdownMenuItem(
          value: 'creator', child: Text('Создатель (Creator)')),
    ],
  ];
}

Color _roleColor(SystemRole role) {
  switch (role) {
    case SystemRole.creator:
      return Colors.purple;
    case SystemRole.director:
      return Colors.orange;
    case SystemRole.accountant:
      return AppColors.primary;
  }
}

class _RoleBadge extends StatelessWidget {
  const _RoleBadge({required this.role});
  final SystemRole role;

  @override
  Widget build(BuildContext context) {
    final color = _roleColor(role);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        role.displayNameRu,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.isActive});
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8, height: 8,
          decoration: BoxDecoration(color: isActive ? Colors.green : Colors.red, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          isActive ? 'Активен' : 'Заблокирован',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: isActive ? Colors.green : Colors.red),
        ),
      ],
    );
  }
}

class _BranchChip extends StatelessWidget {
  const _BranchChip({
    required this.branch,
    required this.assignedCount,
    this.onTap,
  });
  final Branch branch;
  final int assignedCount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final content = Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : AppColors.lightCard,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 32, height: 32,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: Text(
                branch.code.substring(0, branch.code.length.clamp(0, 2)),
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.primary),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(branch.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              Text('${branch.baseCurrency} • $assignedCount бухгалтер(ов)',
                style: TextStyle(fontSize: 11, color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
            ],
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        child: content,
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.label, required this.icon});
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : AppColors.lightCardHover,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 11, color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
        ],
      ),
    );
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// Dialogs
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

class _AssignAccountantsDialog extends StatefulWidget {
  const _AssignAccountantsDialog({
    required this.branch,
    required this.users,
    required this.onUpdated,
  });
  final Branch branch;
  final List<AppUser> users;
  final VoidCallback onUpdated;

  @override
  State<_AssignAccountantsDialog> createState() => _AssignAccountantsDialogState();
}

class _AssignAccountantsDialogState extends State<_AssignAccountantsDialog> {
  late final Map<String, bool> _localAccess;

  @override
  void initState() {
    super.initState();
    _localAccess = {
      for (final u in widget.users.where((u) => u.role == SystemRole.accountant))
        u.id: u.assignedBranchIds.contains(widget.branch.id),
    };
  }

  Future<void> _toggleAccess(AppUser user, bool grant) async {
    setState(() => _localAccess[user.id] = grant);
    final newBranches = List<String>.from(user.assignedBranchIds);
    if (grant) {
      if (!newBranches.contains(widget.branch.id)) newBranches.add(widget.branch.id);
    } else {
      newBranches.remove(widget.branch.id);
    }
    final result = await sl<UserRemoteDataSource>().updateUser(
      userId: user.id,
      assignedBranchIds: newBranches,
    );
    if (mounted) {
      if (result['success'] == true) {
        context.showSuccessSnackBar(
          grant ? '${user.displayName}: доступ к ${widget.branch.name}' : '${user.displayName}: доступ убран',
        );
        widget.onUpdated();
      } else {
        setState(() => _localAccess[user.id] = !grant);
        context.showSnackBar(result['error']?.toString() ?? 'Ошибка', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final accountants = widget.users.where((u) => u.role == SystemRole.accountant).toList();
    return AlertDialog(
      title: Row(
        children: [
          Icon(AppIcons.manage_accounts, color: AppColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Доступ к филиалу'),
                Text(widget.branch.name, style: TextStyle(fontSize: 13, fontWeight: FontWeight.normal, color: context.isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: accountants.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                  'Нет бухгалтеров. Добавьте сотрудников с ролью «Бухгалтер» во вкладке «Сотрудники».',
                  style: TextStyle(color: context.isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary),
                ),
              )
            : ListView.separated(
                    shrinkWrap: true,
                    itemCount: accountants.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final user = accountants[i];
                      final hasAccess = _localAccess[user.id] ?? user.assignedBranchIds.contains(widget.branch.id);
                      return CheckboxListTile(
                        dense: true,
                        title: Text(user.displayName, style: const TextStyle(fontSize: 14)),
                        subtitle: Text(user.email, style: TextStyle(fontSize: 11, color: context.isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                        value: hasAccess,
                        onChanged: (v) => _toggleAccess(user, v ?? false),
                      );
                    },
                  ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Закрыть'),
        ),
      ],
    );
  }
}

class _CreateUserDialog extends StatefulWidget {
  const _CreateUserDialog({required this.branches, required this.onCreated});
  final List<Branch> branches;
  final VoidCallback onCreated;

  @override
  State<_CreateUserDialog> createState() => _CreateUserDialogState();
}

class _CreateUserDialogState extends State<_CreateUserDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  String _role = 'accountant';
  final Set<String> _selectedBranches = {};
  AccountantPermissions _permissions = AccountantPermissions.all;
  bool _loading = false;
  bool _obscure = true;
  Object? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  /// Страна телефона по умолчанию — по валюте первого выбранного филиала.
  PhoneCountry get _defaultPhoneCountry {
    for (final b in widget.branches) {
      if (_selectedBranches.contains(b.id)) {
        return PhoneCountry.forCurrency(b.baseCurrency) ?? PhoneCountry.uz;
      }
    }
    return PhoneCountry.uz;
  }

  @override
  Widget build(BuildContext context) {
    // Creator и Director не привязываются к филиалам и не имеют гранулярных
    // разрешений (директор управляет бухгалтерами, а не операциями).
    final isCreatorRole = _role == 'creator' || _role == 'director';

    return AlertDialog(
      title: const Row(
        children: [
          Icon(AppIcons.person_add, color: AppColors.secondary),
          SizedBox(width: 10),
          Text('Новый сотрудник'),
        ],
      ),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Полное имя *',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(AppIcons.person_outline),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Введите имя' : null,
                ),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  controller: _emailCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Email *',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(AppIcons.email),
                  ),
                  keyboardType: TextInputType.emailAddress,
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) return 'Введите email';
                    if (!v.contains('@')) return 'Некорректный email';
                    return null;
                  },
                ),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  controller: _passCtrl,
                  obscureText: _obscure,
                  decoration: InputDecoration(
                    labelText: 'Пароль *',
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(AppIcons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(_obscure ? AppIcons.visibility : AppIcons.visibility_off),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                  validator: (v) {
                    if (v == null || v.isEmpty) return 'Введите пароль';
                    if (v.length < 6) return 'Минимум 6 символов';
                    return null;
                  },
                ),
                const SizedBox(height: AppSpacing.md),
                PhoneField(
                  controller: _phoneCtrl,
                  defaultCountry: _defaultPhoneCountry,
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String>(
                  key: ValueKey('role-$_role'),
                  initialValue: _role,
                  decoration: const InputDecoration(
                    labelText: 'Роль *',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(AppIcons.admin_panel_settings),
                  ),
                  items: _roleItems(_currentUserRole(context)),
                  onChanged: (v) => setState(() => _role = v ?? 'accountant'),
                ),

                if (!isCreatorRole && widget.branches.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Text('Доступ к филиалам',
                    style: context.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: AppSpacing.xs),
                  Text('Выберите филиалы, к которым будет иметь доступ бухгалтер',
                    style: TextStyle(fontSize: 12, color: context.isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                  const SizedBox(height: AppSpacing.sm),
                  ...widget.branches.map((branch) {
                    return CheckboxListTile(
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(branch.name, style: const TextStyle(fontSize: 14)),
                      subtitle: Text(branch.baseCurrency, style: const TextStyle(fontSize: 11)),
                      value: _selectedBranches.contains(branch.id),
                      onChanged: (checked) {
                        setState(() {
                          if (checked == true) {
                            _selectedBranches.add(branch.id);
                          } else {
                            _selectedBranches.remove(branch.id);
                          }
                        });
                      },
                    );
                  }),
                ],

                if (!isCreatorRole) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Text('Чем может заниматься бухгалтер',
                    style: context.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: AppSpacing.xs),
                  Text('Включите только те разделы, к которым нужен доступ',
                    style: TextStyle(fontSize: 12, color: context.isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                  const SizedBox(height: AppSpacing.sm),
                  ..._permissionCheckboxes(context),
                ],

                if (isCreatorRole) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: (_role == 'director' ? Colors.orange : Colors.purple)
                          .withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                      border: Border.all(
                        color: (_role == 'director'
                                ? Colors.orange
                                : Colors.purple)
                            .withValues(alpha: 0.2),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(AppIcons.info_outline,
                            size: 18,
                            color: _role == 'director'
                                ? Colors.orange
                                : Colors.purple),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _role == 'director'
                                ? 'Director управляет бухгалтерами; не видит других директоров и Creator''ов'
                                : 'Creator получит полный доступ ко всем филиалам и операциям',
                            style: TextStyle(
                              fontSize: 12,
                              color: _role == 'director'
                                  ? Colors.orange
                                  : Colors.purple,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  FormErrorBanner(
                    error: _error,
                    title: 'Сотрудник не создан',
                    onRetry: _submit,
                    onDismiss: () => setState(() => _error = null),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Отмена')),
        FilledButton.icon(
          onPressed: _loading ? null : _submit,
          icon: _loading
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(AppIcons.check),
          label: const Text('Создать'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!validateAppForm(_formKey)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final ds = sl<UserRemoteDataSource>();
      final result = await ds.createUser(
        email: _emailCtrl.text.trim(),
        password: _passCtrl.text,
        displayName: _nameCtrl.text.trim(),
        role: _role,
        assignedBranchIds: _selectedBranches.toList(),
        permissions: _permissions,
      );
      if (!mounted) return;
      if (result['success'] == true) {
        // Телефон — отдельным вызовом профиля (createUser его не принимает).
        // Сотрудник уже создан: ошибку телефона не превращаем в повторное
        // создание, а сообщаем отдельно.
        final phone = PhoneField.e164Of(_phoneCtrl.text,
            defaultCountry: _defaultPhoneCountry);
        final userId = result['userId']?.toString();
        Object? phoneError;
        if (phone != null && phone.isNotEmpty && userId != null) {
          try {
            await ds.updateUserProfile(userId, phone: phone);
          } catch (e) {
            phoneError = e;
          }
        }
        if (!mounted) return;
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        widget.onCreated();
        if (phoneError != null) {
          messenger.showSnackBar(SnackBar(
            content: Text('Сотрудник создан, но телефон не сохранён: '
                '${humanizeError(phoneError)}'),
            behavior: SnackBarBehavior.floating,
          ));
        }
      } else {
        _showError(result['error']?.toString() ?? 'Ошибка');
      }
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Ошибка — плашкой внутри формы (SnackBar под модальным окном не виден).
  void _showError(Object error) {
    setState(() => _error = error);
  }

  List<Widget> _permissionCheckboxes(BuildContext context) {
    return [
      _PermissionPresetPicker(
        current: _permissions,
        onApply: (preset) => setState(() => _permissions = preset),
      ),
      const SizedBox(height: 6),
      const Divider(height: 1),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Переводы', style: TextStyle(fontSize: 14)), value: _permissions.canTransfers, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canTransfers: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Управление переводами', style: TextStyle(fontSize: 14)), value: _permissions.canManageTransfers, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canManageTransfers: v ?? false))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Пополнение филиала', style: TextStyle(fontSize: 14)), value: _permissions.canBranchTopUp, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canBranchTopUp: v ?? false))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Покупки', style: TextStyle(fontSize: 14)), value: _permissions.canPurchases, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canPurchases: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Управление покупками', style: TextStyle(fontSize: 14)), value: _permissions.canManagePurchases, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canManagePurchases: v ?? false))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Клиенты', style: TextStyle(fontSize: 14)), value: _permissions.canClients, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canClients: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Журнал операций', style: TextStyle(fontSize: 14)), value: _permissions.canLedger, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canLedger: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Аналитика', style: TextStyle(fontSize: 14)), value: _permissions.canAnalytics, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canAnalytics: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Отчёты', style: TextStyle(fontSize: 14)), value: _permissions.canReports, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canReports: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Курсы валют', style: TextStyle(fontSize: 14)), value: _permissions.canExchangeRates, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canExchangeRates: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Просмотр филиалов', style: TextStyle(fontSize: 14)), value: _permissions.canBranchesView, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canBranchesView: v ?? true))),
    ];
  }
}

// ─── Edit User Dialog ───

class _EditUserDialog extends StatefulWidget {
  const _EditUserDialog({required this.user, required this.branches, required this.onUpdated});
  final AppUser user;
  final List<Branch> branches;
  final VoidCallback onUpdated;

  @override
  State<_EditUserDialog> createState() => _EditUserDialogState();
}

class _EditUserDialogState extends State<_EditUserDialog> {
  final _formKey = GlobalKey<FormState>();
  late String _role;
  late bool _isActive;
  late Set<String> _assignedBranches;
  late AccountantPermissions _permissions;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _phoneCtrl;
  bool _loading = false;
  Object? _error;

  /// E.164 из PhoneField; пока поле не трогали — телефон не меняем.
  String? _phoneE164;
  bool _phoneTouched = false;

  @override
  void initState() {
    super.initState();
    _role = widget.user.role.name;
    _isActive = widget.user.isActive;
    _assignedBranches = Set.from(widget.user.assignedBranchIds);
    _permissions = widget.user.permissions;
    _nameCtrl = TextEditingController(text: widget.user.displayName);
    _emailCtrl = TextEditingController(text: widget.user.email);
    _phoneCtrl = TextEditingController(text: widget.user.phone ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  /// Страна телефона по умолчанию — по валюте первого филиала сотрудника.
  PhoneCountry get _defaultPhoneCountry {
    for (final b in widget.branches) {
      if (_assignedBranches.contains(b.id)) {
        return PhoneCountry.forCurrency(b.baseCurrency) ?? PhoneCountry.uz;
      }
    }
    return PhoneCountry.uz;
  }

  @override
  Widget build(BuildContext context) {
    final isPrivileged =
        _role == 'admin' || _role == 'creator' || _role == 'director';

    return AlertDialog(
      title: Row(
        children: [
          const Icon(AppIcons.manage_accounts),
          const SizedBox(width: 10),
          Expanded(child: Text('Редактировать: ${widget.user.displayName}', overflow: TextOverflow.ellipsis)),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Полное имя *',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(AppIcons.person_outline),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Введите имя' : null,
              ),
              const SizedBox(height: AppSpacing.md),
              PhoneField(
                controller: _phoneCtrl,
                defaultCountry: _defaultPhoneCountry,
                onChanged: (e164) {
                  _phoneTouched = true;
                  _phoneE164 = e164;
                },
              ),
              const SizedBox(height: AppSpacing.md),

              // Email — теперь редактируемый (через защищённую Edge Function).
              TextFormField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(AppIcons.email),
                  helperText: 'Меняется через защищённую серверную функцию',
                ),
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return 'Введите email';
                  if (!v.contains('@')) return 'Некорректный email';
                  return null;
                },
              ),
              const SizedBox(height: AppSpacing.md),

              DropdownButtonFormField<String>(
                key: ValueKey('edit-role-$_role'),
                initialValue: _role,
                decoration: const InputDecoration(
                  labelText: 'Роль',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(AppIcons.admin_panel_settings),
                ),
                items: _roleItems(_currentUserRole(context)),
                onChanged: _currentUserRole(context) == SystemRole.creator
                    ? (v) => setState(() => _role = v ?? _role)
                    : null,
              ),
              const SizedBox(height: AppSpacing.md),

              // Active switch
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                  border: Border.all(color: context.isDark ? AppColors.darkBorder : AppColors.lightBorder),
                ),
                child: SwitchListTile(
                  title: const Text('Активный аккаунт', style: TextStyle(fontSize: 14)),
                  subtitle: Text(
                    _isActive ? 'Сотрудник может входить в систему' : 'Доступ заблокирован',
                    style: const TextStyle(fontSize: 12),
                  ),
                  value: _isActive,
                  onChanged: (v) => setState(() => _isActive = v),
                ),
              ),

              if (!isPrivileged && widget.branches.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                Text('Доступ к филиалам',
                  style: context.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: AppSpacing.sm),
                ...widget.branches.map((branch) {
                  return CheckboxListTile(
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(branch.name, style: const TextStyle(fontSize: 14)),
                    subtitle: Text(branch.baseCurrency, style: const TextStyle(fontSize: 11)),
                    value: _assignedBranches.contains(branch.id),
                    onChanged: (checked) {
                      setState(() {
                        if (checked == true) {
                          _assignedBranches.add(branch.id);
                        } else {
                          _assignedBranches.remove(branch.id);
                        }
                      });
                    },
                  );
                }),
              ],

              if (!isPrivileged) ...[
                const SizedBox(height: AppSpacing.lg),
                Text('Чем может заниматься бухгалтер',
                  style: context.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: AppSpacing.sm),
                ..._editPermissionCheckboxes(),
              ],
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                FormErrorBanner(
                  error: _error,
                  title: 'Изменения не сохранены',
                  onRetry: _submit,
                  onDismiss: () => setState(() => _error = null),
                ),
              ],
            ],
          ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Отмена')),
        FilledButton.icon(
          onPressed: _loading ? null : _submit,
          icon: _loading
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(AppIcons.save),
          label: const Text('Сохранить'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!validateAppForm(_formKey)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final ds = sl<UserRemoteDataSource>();
      final roleChanged = _role != widget.user.role.name;
      final emailChanged = _emailCtrl.text.trim().toLowerCase() !=
          widget.user.email.toLowerCase();
      final result = await ds.updateUser(
        userId: widget.user.id,
        role: roleChanged ? _role : null,
        isActive: _isActive,
        assignedBranchIds: _assignedBranches.toList(),
        permissions: _permissions,
        displayName: _nameCtrl.text.trim() != widget.user.displayName ? _nameCtrl.text.trim() : null,
        email: emailChanged ? _emailCtrl.text.trim() : null,
      );
      if (!mounted) return;
      if (result['success'] != true) {
        setState(() => _error = result['error']?.toString() ??
            'Не удалось сохранить изменения.');
        return;
      }
      // Телефон сотрудника хранится в E.164; '' — очистить.
      if (_phoneTouched) {
        final newPhone = _phoneE164 ?? '';
        if (newPhone != (widget.user.phone ?? '')) {
          await ds.updateUserProfile(widget.user.id, phone: newPhone);
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onUpdated();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Widget> _editPermissionCheckboxes() {
    return [
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Переводы', style: TextStyle(fontSize: 14)), value: _permissions.canTransfers, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canTransfers: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Управление переводами', style: TextStyle(fontSize: 14)), value: _permissions.canManageTransfers, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canManageTransfers: v ?? false))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Пополнение филиала', style: TextStyle(fontSize: 14)), value: _permissions.canBranchTopUp, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canBranchTopUp: v ?? false))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Покупки', style: TextStyle(fontSize: 14)), value: _permissions.canPurchases, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canPurchases: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Управление покупками', style: TextStyle(fontSize: 14)), value: _permissions.canManagePurchases, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canManagePurchases: v ?? false))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Клиенты', style: TextStyle(fontSize: 14)), value: _permissions.canClients, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canClients: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Журнал операций', style: TextStyle(fontSize: 14)), value: _permissions.canLedger, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canLedger: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Аналитика', style: TextStyle(fontSize: 14)), value: _permissions.canAnalytics, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canAnalytics: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Отчёты', style: TextStyle(fontSize: 14)), value: _permissions.canReports, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canReports: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Курсы валют', style: TextStyle(fontSize: 14)), value: _permissions.canExchangeRates, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canExchangeRates: v ?? true))),
      CheckboxListTile(dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Просмотр филиалов', style: TextStyle(fontSize: 14)), value: _permissions.canBranchesView, onChanged: (v) => setState(() => _permissions = _permissions.copyWith(canBranchesView: v ?? true))),
    ];
  }
}

// ─── Edit Branch Dialog ───

class _EditBranchDialog extends StatefulWidget {
  const _EditBranchDialog({required this.branch, required this.onUpdated});
  final Branch branch;
  final VoidCallback onUpdated;

  @override
  State<_EditBranchDialog> createState() => _EditBranchDialogState();
}

class _EditBranchDialogState extends State<_EditBranchDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _codeCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _notesCtrl;
  late String _currency;
  late String _originalCode;
  bool _loading = false;
  Object? _error;

  /// E.164 из PhoneField; пока поле не трогали — шлём прежний номер.
  String? _phoneE164;
  bool _phoneTouched = false;

  static const _currencies = ['USD', 'USDT', 'EUR', 'RUB', 'UZS', 'AED', 'CNY', 'KZT', 'TJS', 'TRY', 'KGS'];

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.branch.name);
    _codeCtrl = TextEditingController(text: widget.branch.code);
    _addressCtrl = TextEditingController(text: widget.branch.address ?? '');
    _phoneCtrl = TextEditingController(text: widget.branch.phone ?? '');
    _notesCtrl = TextEditingController(text: widget.branch.notes ?? '');
    _originalCode = widget.branch.code;
    _currency = widget.branch.baseCurrency;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _addressCtrl.dispose();
    _phoneCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!validateAppForm(_formKey)) return;
    final newCode = _codeCtrl.text.trim().toUpperCase();
    final codeChanged = newCode != _originalCode;

    // F6: смена кода филиала — только с причиной (пишется в
    // branch_code_history и журнал аудита).
    String? codeReason;
    if (codeChanged) {
      codeReason = await showReasonConfirmDialog(
        context,
        title: 'Подтвердите смену кода',
        message: 'Код филиала будет изменён: «$_originalCode» → «$newCode»',
        consequences: const [
          'Старый код останется в номерах прежних переводов и в журнале',
          'Изменение будет записано в историю кодов филиала',
        ],
        confirmLabel: 'Изменить код',
        icon: AppIcons.code,
        reasonLabel: 'Причина смены кода',
        quickReasons: const [
          'Ошибка в коде',
          'Переименование филиала',
          'Унификация кодов',
        ],
      );
      if (codeReason == null || !mounted) return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = sl<BranchRepository>();
    final result = await repo.updateBranch(
      branchId: widget.branch.id,
      name: _nameCtrl.text.trim(),
      code: newCode,
      baseCurrency: _currency,
      address: _addressCtrl.text.trim(),
      phone: _phoneTouched ? (_phoneE164 ?? '') : (widget.branch.phone ?? ''),
      notes: _notesCtrl.text.trim(),
      codeChangeReason: codeChanged ? codeReason : null,
    );
    if (!mounted) return;
    setState(() => _loading = false);
    result.fold(
      (failure) => setState(() => _error = failure),
      (_) {
        Navigator.of(context).pop();
        widget.onUpdated();
      },
    );
  }

  Future<void> _toggleArchive() async {
    final isArchived = !widget.branch.isActive;
    final action = isArchived ? 'Восстановить' : 'Архивировать';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('$action филиал?'),
        content: Text(isArchived
            ? 'Филиал «${widget.branch.name}» вернётся в список активных.'
            : 'Филиал «${widget.branch.name}» станет неактивным. '
                'Все данные (счета, переводы, покупки) сохраняются. '
                'Бухгалтеры филиала потеряют доступ к данным.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _loading = true);
    final ds = sl<BranchRemoteDataSource>();
    try {
      await ds.archiveBranch(branchId: widget.branch.id, archive: !isArchived);
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onUpdated();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isArchived = !widget.branch.isActive;
    return AlertDialog(
      title: Row(
        children: [
          const Icon(AppIcons.edit, color: AppColors.primary),
          const SizedBox(width: 10),
          const Expanded(child: Text('Изменить филиал')),
          if (isArchived)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text('В архиве', style: TextStyle(fontSize: 11)),
            ),
        ],
      ),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  maxLength: FieldLimits.entityName,
                  buildCounter: FieldLimits.noCounter,
                  controller: _nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Название филиала *',
                    border: OutlineInputBorder(),
                    hintText: 'Ташкент',
                    prefixIcon: Icon(AppIcons.business),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Введите название' : null,
                ),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  controller: _codeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Код филиала *',
                    helperText: 'Смена кода требует подтверждения и пишется в аудит',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(AppIcons.code),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Введите код' : null,
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String>(
                  key: ValueKey('edit-branch-curr-$_currency'),
                  initialValue: _currency,
                  decoration: const InputDecoration(
                    labelText: 'Базовая валюта *',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(AppIcons.currency_exchange),
                  ),
                  items: _currencies.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                  onChanged: (v) => setState(() => _currency = v ?? 'USD'),
                ),
                const SizedBox(height: AppSpacing.lg),
                const Divider(),
                const SizedBox(height: AppSpacing.sm),
                Row(children: const [
                  Icon(AppIcons.contacts, size: 18),
                  SizedBox(width: 6),
                  Text('Контакты', style: TextStyle(fontWeight: FontWeight.w600)),
                ]),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  controller: _addressCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Адрес',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(AppIcons.place),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                PhoneField(
                  controller: _phoneCtrl,
                  defaultCountry:
                      PhoneCountry.forCurrency(_currency) ?? PhoneCountry.uz,
                  onChanged: (e164) {
                    _phoneTouched = true;
                    _phoneE164 = e164;
                  },
                ),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  maxLength: FieldLimits.note,
                  buildCounter: FieldLimits.noCounter,
                  controller: _notesCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Заметки',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(AppIcons.note),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                OutlinedButton.icon(
                  onPressed: _loading ? null : _toggleArchive,
                  icon: Icon(isArchived ? AppIcons.unarchive : AppIcons.archive,
                      color: isArchived ? AppColors.success : AppColors.warning),
                  label: Text(isArchived ? 'Восстановить филиал' : 'Архивировать филиал',
                      style: TextStyle(color: isArchived ? AppColors.success : AppColors.warning)),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: isArchived ? AppColors.success : AppColors.warning),
                    minimumSize: const Size.fromHeight(42),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  FormErrorBanner(
                    error: _error,
                    title: 'Филиал не сохранён',
                    onDismiss: () => setState(() => _error = null),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Отмена')),
        FilledButton.icon(
          onPressed: _loading ? null : _submit,
          icon: _loading
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(AppIcons.check),
          label: const Text('Сохранить'),
        ),
      ],
    );
  }
}

// ─── Create Branch Dialog ───

class _CreateBranchDialog extends StatefulWidget {
  const _CreateBranchDialog({required this.onCreated});
  final VoidCallback onCreated;

  @override
  State<_CreateBranchDialog> createState() => _CreateBranchDialogState();
}

class _CreateBranchDialogState extends State<_CreateBranchDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  String _currency = 'USD';
  bool _loading = false;
  Object? _error;
  String? _phoneE164;
  bool _phoneTouched = false;

  static const _currencies = ['USD', 'USDT', 'EUR', 'RUB', 'UZS', 'AED', 'CNY', 'KZT', 'TJS', 'TRY', 'KGS'];

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _addressCtrl.dispose();
    _phoneCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(AppIcons.add_business, color: AppColors.primary),
          SizedBox(width: 10),
          Text('Новый филиал'),
        ],
      ),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  maxLength: FieldLimits.entityName,
                  buildCounter: FieldLimits.noCounter,
                  controller: _nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Название филиала *',
                    border: OutlineInputBorder(),
                    hintText: 'Москва',
                    prefixIcon: Icon(AppIcons.business),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Введите название' : null,
                ),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  controller: _codeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Код филиала *',
                    border: OutlineInputBorder(),
                    hintText: 'MSK',
                    prefixIcon: Icon(AppIcons.code),
                  ),
                  textCapitalization: TextCapitalization.characters,
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Введите код' : null,
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String>(
                  key: ValueKey('new-branch-curr-$_currency'),
                  initialValue: _currency,
                  decoration: const InputDecoration(
                    labelText: 'Базовая валюта *',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(AppIcons.currency_exchange),
                  ),
                  items: _currencies.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                  onChanged: (v) => setState(() => _currency = v ?? 'USD'),
                ),
                const SizedBox(height: AppSpacing.lg),
                const Divider(),
                const SizedBox(height: AppSpacing.sm),
                Row(children: const [
                  Icon(AppIcons.contacts, size: 18),
                  SizedBox(width: 6),
                  Text('Контакты (опционально)', style: TextStyle(fontWeight: FontWeight.w600)),
                ]),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  controller: _addressCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Адрес',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(AppIcons.place),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                PhoneField(
                  controller: _phoneCtrl,
                  defaultCountry:
                      PhoneCountry.forCurrency(_currency) ?? PhoneCountry.uz,
                  onChanged: (e164) {
                    _phoneTouched = true;
                    _phoneE164 = e164;
                  },
                ),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  maxLength: FieldLimits.note,
                  buildCounter: FieldLimits.noCounter,
                  controller: _notesCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Заметки',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(AppIcons.note),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  FormErrorBanner(
                    error: _error,
                    title: 'Филиал не создан',
                    onRetry: _submit,
                    onDismiss: () => setState(() => _error = null),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Отмена')),
        FilledButton.icon(
          onPressed: _loading ? null : _submit,
          icon: _loading
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(AppIcons.check),
          label: const Text('Создать'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!validateAppForm(_formKey)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final phone = _phoneTouched
        ? _phoneE164
        : PhoneField.e164Of(_phoneCtrl.text,
            defaultCountry:
                PhoneCountry.forCurrency(_currency) ?? PhoneCountry.uz);
    final repo = sl<BranchRepository>();
    final result = await repo.createBranch(
      name: _nameCtrl.text.trim(),
      code: _codeCtrl.text.trim().toUpperCase(),
      baseCurrency: _currency,
      address: _addressCtrl.text.trim().isEmpty ? null : _addressCtrl.text.trim(),
      phone: (phone == null || phone.isEmpty) ? null : phone,
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _loading = false);
    result.fold(
      (failure) => setState(() => _error = failure),
      (_) {
        Navigator.of(context).pop();
        widget.onCreated();
      },
    );
  }
}

// ─── Add Account Dialog ───

class _AddAccountDialog extends StatefulWidget {
  const _AddAccountDialog({required this.branch, required this.onCreated});
  final Branch branch;
  final VoidCallback onCreated;

  @override
  State<_AddAccountDialog> createState() => _AddAccountDialogState();
}

class _AddAccountDialogState extends State<_AddAccountDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _cardNumberCtrl = TextEditingController();
  final _cardholderCtrl = TextEditingController();
  final _bankCtrl = TextEditingController();
  final _expiryCtrl = TextEditingController(); // MM/YY
  final _notesCtrl = TextEditingController();
  AccountType _type = AccountType.cash;
  late String _currency;
  bool _loading = false;
  Object? _error;

  static const _currencies = ['USD', 'USDT', 'EUR', 'RUB', 'UZS', 'AED', 'CNY', 'KZT', 'TJS', 'TRY', 'KGS'];

  @override
  void initState() {
    super.initState();
    _currency = widget.branch.baseCurrency;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _cardNumberCtrl.dispose();
    _cardholderCtrl.dispose();
    _bankCtrl.dispose();
    _expiryCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isCard = _type == AccountType.card;
    return AlertDialog(
      title: Text('Новый счёт — ${widget.branch.name}'),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  maxLength: FieldLimits.entityName,
                  buildCounter: FieldLimits.noCounter,
                  controller: _nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Название счёта *',
                    border: OutlineInputBorder(),
                    hintText: 'Касса USD',
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Введите название' : null,
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<AccountType>(
                  key: ValueKey('acc-type-$_type'),
                  initialValue: _type,
                  decoration: const InputDecoration(labelText: 'Тип счёта', border: OutlineInputBorder()),
                  items: AccountType.values.map((t) => DropdownMenuItem(value: t, child: Text(t.displayName))).toList(),
                  onChanged: (v) => setState(() => _type = v ?? AccountType.cash),
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String>(
                  key: ValueKey('acc-curr-$_currency'),
                  initialValue: _currency,
                  decoration: const InputDecoration(labelText: 'Валюта', border: OutlineInputBorder()),
                  items: _currencies.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                  onChanged: (v) => setState(() => _currency = v ?? 'USD'),
                ),
                if (isCard) ...[
                  const SizedBox(height: AppSpacing.lg),
                  const Divider(),
                  const SizedBox(height: AppSpacing.sm),
                  Row(children: const [
                    Icon(AppIcons.credit_card, size: 18),
                    SizedBox(width: 6),
                    Text('Данные карты', style: TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                  const SizedBox(height: AppSpacing.sm),
                  TextFormField(
                    controller: _cardNumberCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Номер карты',
                      hintText: '1234 5678 9012 3456',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  TextFormField(
                    controller: _cardholderCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Держатель (как на карте)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Row(children: [
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        controller: _bankCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Банк',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: TextFormField(
                        controller: _expiryCtrl,
                        decoration: const InputDecoration(
                          labelText: 'MM/YY',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: AppSpacing.sm),
                  TextFormField(
                    maxLength: FieldLimits.note,
                    buildCounter: FieldLimits.noCounter,
                    controller: _notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Заметки',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  FormErrorBanner(
                    error: _error,
                    title: 'Счёт не создан',
                    onRetry: _submit,
                    onDismiss: () => setState(() => _error = null),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Отмена')),
        FilledButton(
          onPressed: _loading ? null : _submit,
          child: _loading
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('Добавить'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!validateAppForm(_formKey)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = sl<BranchRepository>();
    final isCard = _type == AccountType.card;
    final (mm, yy) = _parseExpiry(_expiryCtrl.text);
    final result = await repo.createBranchAccount(
      branchId: widget.branch.id,
      name: _nameCtrl.text.trim(),
      type: _type,
      currency: _currency,
      cardNumber: isCard ? _cardNumberCtrl.text.trim() : null,
      cardholderName: isCard ? _cardholderCtrl.text.trim() : null,
      bankName: isCard ? _bankCtrl.text.trim() : null,
      expiryMonth: isCard ? mm : null,
      expiryYear: isCard ? yy : null,
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _loading = false);
    result.fold(
      (failure) => setState(() => _error = failure),
      (_) {
        Navigator.of(context).pop();
        widget.onCreated();
      },
    );
  }
}

/// Parse 'MM/YY' or 'MM/YYYY' → (month, fullYear). Returns (null, null) on
/// empty or invalid input.
(int?, int?) _parseExpiry(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return (null, null);
  final parts = s.split(RegExp(r'[/\-\s]+'));
  if (parts.length != 2) return (null, null);
  final mm = int.tryParse(parts[0]);
  var yy = int.tryParse(parts[1]);
  if (mm == null || yy == null) return (null, null);
  if (mm < 1 || mm > 12) return (null, null);
  if (yy < 100) yy = 2000 + yy;
  if (yy < 2000 || yy > 2100) return (null, null);
  return (mm, yy);
}

String _formatExpiry(int? mm, int? yy) {
  if (mm == null || yy == null) return '';
  final m = mm.toString().padLeft(2, '0');
  final y = (yy % 100).toString().padLeft(2, '0');
  return '$m/$y';
}

// ─── Edit Account Dialog (Creator only) ───

class _EditAccountDialog extends StatefulWidget {
  const _EditAccountDialog({
    required this.account,
    required this.branch,
    required this.onUpdated,
  });
  final BranchAccount account;
  final Branch branch;
  final VoidCallback onUpdated;

  @override
  State<_EditAccountDialog> createState() => _EditAccountDialogState();
}

class _EditAccountDialogState extends State<_EditAccountDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _cardNumberCtrl;
  late final TextEditingController _cardholderCtrl;
  late final TextEditingController _bankCtrl;
  late final TextEditingController _expiryCtrl;
  late final TextEditingController _notesCtrl;
  late AccountType _type;
  late String _currency;
  bool _loading = false;
  bool _revealCard = false;
  bool _clearCard = false;
  Object? _error;

  /// F6: есть ли проводки по счёту. Пока не проверили (`_opsChecked`) и
  /// если проводки есть или проверка не удалась — валюта и тип заблокированы.
  bool _opsChecked = false;
  bool? _hasOps;

  bool get _lockCurrencyAndType => !_opsChecked || _hasOps != false;

  static const _currencies = ['USD', 'USDT', 'EUR', 'RUB', 'UZS', 'AED', 'CNY', 'KZT', 'TJS', 'TRY', 'KGS'];

  @override
  void initState() {
    super.initState();
    final a = widget.account;
    _nameCtrl = TextEditingController(text: a.name);
    // SEC: НЕ префиллим полный PAN. Сервер отдаёт только last4; поле оставляем
    // пустым (маскированный плейсхолдер показывает текущую карту). Пустое поле
    // при сохранении НЕ перезатирает уже сохранённый номер (см. _submit).
    _cardNumberCtrl = TextEditingController();
    _cardholderCtrl = TextEditingController(text: a.cardholderName ?? '');
    _bankCtrl = TextEditingController(text: a.bankName ?? '');
    _expiryCtrl = TextEditingController(text: _formatExpiry(a.expiryMonth, a.expiryYear));
    _notesCtrl = TextEditingController(text: a.notes ?? '');
    _type = a.type;
    _currency = a.currency;
    accountHasOperations(branchId: widget.branch.id, accountId: a.id)
        .then((has) {
      if (!mounted) return;
      setState(() {
        _opsChecked = true;
        _hasOps = has;
      });
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _cardNumberCtrl.dispose();
    _cardholderCtrl.dispose();
    _bankCtrl.dispose();
    _expiryCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isCard = _type == AccountType.card;
    final a = widget.account;
    final isArchived = !a.isActive;
    return AlertDialog(
      title: Row(
        children: [
          const Icon(AppIcons.edit, color: AppColors.secondary),
          const SizedBox(width: 10),
          const Expanded(child: Text('Изменить счёт')),
          if (isArchived)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text('В архиве', style: TextStyle(fontSize: 11)),
            ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                maxLength: FieldLimits.entityName,
                buildCounter: FieldLimits.noCounter,
                controller: _nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Название счёта *',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(AppIcons.account_balance_wallet),
                ),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Введите название' : null,
              ),
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<AccountType>(
                key: ValueKey('edit-acc-type-$_type'),
                initialValue: _type,
                decoration: InputDecoration(
                  labelText: 'Тип счёта',
                  border: const OutlineInputBorder(),
                  suffixIcon: _lockCurrencyAndType
                      ? const Icon(AppIcons.lock_outline, size: 18)
                      : null,
                ),
                items: AccountType.values.map((t) => DropdownMenuItem(value: t, child: Text(t.displayName))).toList(),
                onChanged: _lockCurrencyAndType
                    ? null
                    : (v) => setState(() => _type = v ?? _type),
              ),
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<String>(
                key: ValueKey('edit-acc-curr-$_currency'),
                initialValue: _currencies.contains(_currency) ? _currency : null,
                decoration: InputDecoration(
                  labelText: 'Валюта',
                  border: const OutlineInputBorder(),
                  suffixIcon: _lockCurrencyAndType
                      ? const Icon(AppIcons.lock_outline, size: 18)
                      : null,
                  helperText: !_opsChecked
                      ? 'Проверяем историю счёта…'
                      : (_hasOps != false ? accountLockHint(_hasOps) : null),
                  helperMaxLines: 3,
                ),
                hint: Text(_currency),
                items: _currencies.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                onChanged: _lockCurrencyAndType
                    ? null
                    : (v) => setState(() => _currency = v ?? _currency),
              ),
              if (isCard) ...[
                const SizedBox(height: AppSpacing.lg),
                const Divider(),
                const SizedBox(height: AppSpacing.sm),
                Row(children: const [
                  Icon(AppIcons.credit_card, size: 18),
                  SizedBox(width: 6),
                  Text('Данные карты', style: TextStyle(fontWeight: FontWeight.w600)),
                ]),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  controller: _cardNumberCtrl,
                  keyboardType: TextInputType.number,
                  obscureText: !_revealCard,
                  enabled: !_clearCard,
                  decoration: InputDecoration(
                    labelText: 'Номер карты',
                    // Маскированный плейсхолдер — реальный PAN не показываем.
                    hintText: a.cardLast4 != null ? '•••• ${a.cardLast4}' : null,
                    helperText: a.cardLast4 != null
                        ? 'Текущая: •••• ${a.cardLast4}. Оставьте пустым, чтобы не менять.'
                        : null,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(_revealCard ? AppIcons.visibility_off : AppIcons.visibility, size: 20),
                      onPressed: _clearCard ? null : () => setState(() => _revealCard = !_revealCard),
                      tooltip: _revealCard ? 'Скрыть' : 'Показать',
                    ),
                  ),
                ),
                CheckboxListTile(
                  value: _clearCard,
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Удалить номер карты', style: TextStyle(fontSize: 13)),
                  onChanged: (v) => setState(() => _clearCard = v ?? false),
                ),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  controller: _cardholderCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Держатель (как на карте)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(children: [
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _bankCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Банк',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: TextFormField(
                      controller: _expiryCtrl,
                      decoration: const InputDecoration(
                        labelText: 'MM/YY',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  maxLength: FieldLimits.note,
                  buildCounter: FieldLimits.noCounter,
                  controller: _notesCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Заметки',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              // Archive toggle
              OutlinedButton.icon(
                onPressed: _loading ? null : _toggleArchive,
                icon: Icon(isArchived ? AppIcons.unarchive : AppIcons.archive,
                    color: isArchived ? AppColors.success : AppColors.warning),
                label: Text(isArchived ? 'Восстановить из архива' : 'Архивировать счёт',
                    style: TextStyle(color: isArchived ? AppColors.success : AppColors.warning)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: isArchived ? AppColors.success : AppColors.warning),
                  minimumSize: const Size.fromHeight(42),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                FormErrorBanner(
                  error: _error,
                  title: 'Счёт не сохранён',
                  onDismiss: () => setState(() => _error = null),
                ),
              ],
            ],
          ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Отмена')),
        FilledButton.icon(
          onPressed: _loading ? null : _submit,
          icon: _loading
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(AppIcons.save),
          label: const Text('Сохранить'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!validateAppForm(_formKey)) return;
    // Валюту/тип после первой операции не меняем — даже если поле успело
    // измениться до ответа проверки истории.
    final locked = _hasOps != false;
    final type = locked ? widget.account.type : _type;
    final currency = locked ? widget.account.currency : _currency;
    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = sl<BranchRepository>();
    final isCard = type == AccountType.card;
    final (mm, yy) = _parseExpiry(_expiryCtrl.text);
    // SEC: поле префиллится пустым (полный PAN не показываем). Пустое поле =
    // «не менять номер», поэтому отправляем cardNumber только если пользователь
    // действительно ввёл новый номер (и не выбрал «удалить»).
    final typedCard = _cardNumberCtrl.text.trim();
    final result = await repo.updateBranchAccount(
      accountId: widget.account.id,
      name: _nameCtrl.text.trim(),
      type: type,
      currency: currency,
      cardNumber:
          isCard && !_clearCard && typedCard.isNotEmpty ? typedCard : null,
      clearCardNumber: _clearCard,
      cardholderName: isCard ? _cardholderCtrl.text.trim() : null,
      bankName: isCard ? _bankCtrl.text.trim() : null,
      expiryMonth: isCard ? mm : null,
      expiryYear: isCard ? yy : null,
      notes: _notesCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _loading = false);
    result.fold(
      (failure) => setState(() => _error = failure),
      (_) {
        Navigator.of(context).pop();
        widget.onUpdated();
      },
    );
  }

  Future<void> _toggleArchive() async {
    final isArchived = !widget.account.isActive;
    final action = isArchived ? 'Восстановить' : 'Архивировать';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('$action счёт?'),
        content: Text(isArchived
            ? 'Счёт «${widget.account.name}» вернётся в список активных.'
            : 'Счёт «${widget.account.name}» будет скрыт из активных. Баланс и история не пропадут.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _loading = true);
    final ds = sl<BranchRemoteDataSource>();
    try {
      await ds.archiveBranchAccount(accountId: widget.account.id, archive: !isArchived);
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onUpdated();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }
}

// ─── Adjust Balance Dialog ───

class _AdjustBalanceDialog extends StatefulWidget {
  const _AdjustBalanceDialog({
    required this.branch,
    required this.account,
    required this.currentBalance,
    required this.onDone,
  });
  final Branch branch;
  final BranchAccount account;
  final double currentBalance;
  final VoidCallback onDone;

  @override
  State<_AdjustBalanceDialog> createState() => _AdjustBalanceDialogState();
}

class _AdjustBalanceDialogState extends State<_AdjustBalanceDialog> {
  final _formKey = GlobalKey<FormState>();
  final _amountCtrl = MoneyEditingController();
  final _descCtrl = TextEditingController();
  String _operation = 'credit'; // credit = пополнение, debit = списание
  String _refType = 'adjustment'; // adjustment or openingBalance
  bool _loading = false;
  Object? _error;

  /// «Начальный баланс» допустим только на счёт без проводок (AD-11).
  /// `null` — ещё проверяем или проверить не удалось → запрещено.
  bool? _hasOps;
  bool _opsChecked = false;

  bool get _openingAllowed => _opsChecked && _hasOps == false;

  static const _minReason = 5;

  @override
  void initState() {
    super.initState();
    accountHasOperations(
      branchId: widget.branch.id,
      accountId: widget.account.id,
    ).then((has) {
      if (!mounted) return;
      setState(() {
        _opsChecked = true;
        _hasOps = has;
        if (!_openingAllowed && _refType == 'openingBalance') {
          _refType = 'adjustment';
        }
      });
    });
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  String get _currency => widget.account.currency;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final balColor = widget.currentBalance >= 0 ? AppColors.primary : AppColors.error;
    final isCredit = _operation == 'credit';
    final amount = _amountCtrl.decimal;
    final after = amount == null
        ? null
        : widget.currentBalance + (isCredit ? 1 : -1) * amount.toDouble();

    return FormShortcuts(
      onSubmit: _submit,
      autofocus: false,
      child: AlertDialog(
      title: Row(
        children: [
          const Icon(AppIcons.tune, color: AppColors.secondary),
          const SizedBox(width: 10),
          Expanded(child: Text('Корректировка: ${widget.account.name}', overflow: TextOverflow.ellipsis)),
        ],
      ),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Current balance display
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: balColor.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                  border: Border.all(color: balColor.withValues(alpha: 0.2)),
                ),
                child: Row(
                  children: [
                    Icon(AppIcons.account_balance_wallet, size: 20, color: balColor),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Текущий баланс',
                          style: TextStyle(fontSize: 11, color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                        Text(
                          MoneyFormat.formatDouble(widget.currentBalance, _currency),
                          style: FormKitStyle.amount(context,
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: balColor),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              // Operation type
              Text('Тип операции', style: context.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Expanded(
                    child: _OperationCard(
                      label: 'Пополнение',
                      icon: AppIcons.add_circle_outline,
                      color: AppColors.income,
                      selected: isCredit,
                      onTap: () => setState(() => _operation = 'credit'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: _OperationCard(
                      label: 'Списание',
                      icon: AppIcons.remove_circle_outline,
                      color: AppColors.expense,
                      selected: !isCredit,
                      onTap: () => setState(() => _operation = 'debit'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),

              // Reference type
              DropdownButtonFormField<String>(
                key: ValueKey('ref-$_refType-$_openingAllowed'),
                initialValue: _refType,
                decoration: InputDecoration(
                  labelText: 'Основание',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(AppIcons.label_outline),
                  helperText: _openingAllowed
                      ? null
                      : (!_opsChecked
                          ? 'Проверяем историю счёта…'
                          : (_hasOps == null
                              ? 'Не удалось проверить историю счёта — '
                                  '«Начальный баланс» недоступен'
                              : '«Начальный баланс» — только для счёта '
                                  'без операций')),
                  helperMaxLines: 2,
                ),
                items: [
                  const DropdownMenuItem(value: 'adjustment', child: Text('Корректировка')),
                  DropdownMenuItem(
                    value: 'openingBalance',
                    enabled: _openingAllowed,
                    child: Text(
                      'Начальный баланс',
                      style: _openingAllowed
                          ? null
                          : TextStyle(color: Theme.of(context).disabledColor),
                    ),
                  ),
                ],
                onChanged: (v) => setState(() => _refType = v ?? 'adjustment'),
              ),
              const SizedBox(height: AppSpacing.md),

              // Amount
              MoneyField(
                controller: _amountCtrl,
                currency: _currency,
                label: 'Сумма *',
                autofocus: true,
                onChanged: (_) => setState(() {}),
              ),
              if (after != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Баланс станет: ${MoneyFormat.formatDouble(after, _currency)}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: after < 0
                        ? FormKitStyle.negative(context)
                        : (isDark
                            ? AppColors.darkTextSecondary
                            : AppColors.lightTextSecondary),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),

              // F6: основание корректировки обязательно — попадает в журнал.
              ReasonField(
                controller: _descCtrl,
                label: 'Причина корректировки *',
                hint: 'Например: пересчёт кассы 12.03, излишек',
                minLength: _minReason,
                quickReasons: const [
                  'Пересчёт кассы',
                  'Ошибка ввода',
                  'Инкассация',
                  'Начальный остаток',
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                FormErrorBanner(
                  error: _error,
                  title: 'Баланс не изменён',
                  onDismiss: () => setState(() => _error = null),
                ),
              ],
            ],
          ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Отмена')),
        FilledButton.icon(
          onPressed: _loading ? null : _submit,
          icon: _loading
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Icon(isCredit ? AppIcons.add : AppIcons.remove),
          label: Text(isCredit ? 'Пополнить' : 'Списать'),
          style: FilledButton.styleFrom(
            backgroundColor: isCredit ? AppColors.income : AppColors.expense,
          ),
        ),
      ],
      ),
    );
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!validateAppForm(_formKey)) return;
    final amount = _amountCtrl.doubleValue;
    if (amount == null || amount <= 0) return;
    if (_refType == 'openingBalance' && !_openingAllowed) {
      setState(() => _error = const HumanError(
            message: '«Начальный баланс» можно провести только на счёт '
                'без операций. Выберите «Корректировка».',
            kind: HumanErrorKind.validation,
          ));
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final creatorUid = context.read<AuthBloc>().state.user?.id ?? '';
      final ds = sl<LedgerRemoteDataSource>();

      await ds.adjustAccountBalance(
        branchId: widget.branch.id,
        accountId: widget.account.id,
        amount: amount,
        currency: _currency,
        type: _operation,
        referenceType: _refType,
        description: _descCtrl.text.trim(),
        createdBy: creatorUid,
      );

      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onDone();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
}

class _OperationCard extends StatelessWidget {
  const _OperationCard({required this.label, required this.icon, required this.color, required this.selected, required this.onTap});
  final String label;
  final IconData icon;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          border: Border.all(
            color: selected ? color : Colors.grey.withValues(alpha: 0.3),
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 20, color: selected ? color : Colors.grey),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? color : Colors.grey,
            )),
          ],
        ),
      ),
    );
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// TAB 5: Audit log (creator-only by RLS)
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

class _AuditTab extends StatefulWidget {
  const _AuditTab({required this.users, required this.branches});
  final List<AppUser> users;
  final List<Branch> branches;

  @override
  State<_AuditTab> createState() => _AuditTabState();
}

class _AuditTabState extends State<_AuditTab> {
  final _auditDs = sl<AuditRemoteDataSource>();
  String? _entityTypeFilter;
  String? _performerFilter;
  bool _loading = true;
  List<AuditLog> _logs = [];
  List<Map<String, dynamic>> _codeHistory = [];

  static const _entityTypes = <String, String>{
    '': 'Все типы',
    'branch': 'Филиал',
    'branch_account': 'Счёт',
    'user': 'Пользователь',
  };

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final logs = await _auditDs.watchAuditLogs(
        entityType: (_entityTypeFilter?.isEmpty ?? true) ? null : _entityTypeFilter,
        performedBy: _performerFilter,
        limit: 200,
      ).first;
      // branch_code_history — fetch via raw supabase call
      final client = Supabase.instance.client;
      final codeRows = await client
          .from('branch_code_history')
          .select()
          .order('changed_at', ascending: false)
          .limit(50);
      if (!mounted) return;
      setState(() {
        _logs = logs;
        _codeHistory = List<Map<String, dynamic>>.from(codeRows as List);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Не удалось загрузить аудит: ${humanizeError(e)}'),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  String _userName(String userId) {
    if (userId.isEmpty) return 'system';
    final u = widget.users.cast<AppUser?>().firstWhere(
          (u) => u?.id == userId,
          orElse: () => null,
        );
    return u?.displayName ?? userId.substring(0, 8);
  }

  String _branchName(String branchId) {
    if (branchId.isEmpty) return '—';
    final b = widget.branches.cast<Branch?>().firstWhere(
          (b) => b?.id == branchId,
          orElse: () => null,
        );
    return b?.name ?? branchId.substring(0, 8);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final isMobile = !context.isDesktop;

    return Column(
      children: [
        // ─── Toolbar ───
        Padding(
          padding: EdgeInsets.all(isMobile ? AppSpacing.md : AppSpacing.xl),
          child: Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 220,
                child: DropdownButtonFormField<String>(
                  initialValue: _entityTypeFilter ?? '',
                  decoration: const InputDecoration(
                    labelText: 'Тип сущности',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: _entityTypes.entries
                      .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                      .toList(),
                  onChanged: (v) {
                    setState(() => _entityTypeFilter = v);
                    _reload();
                  },
                ),
              ),
              SizedBox(
                width: 240,
                child: DropdownButtonFormField<String>(
                  initialValue: _performerFilter ?? '',
                  decoration: const InputDecoration(
                    labelText: 'Пользователь',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('Все')),
                    ...widget.users.map((u) => DropdownMenuItem(
                          value: u.id,
                          child: Text(u.displayName, overflow: TextOverflow.ellipsis),
                        )),
                  ],
                  onChanged: (v) {
                    setState(() => _performerFilter = (v?.isEmpty ?? true) ? null : v);
                    _reload();
                  },
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: _loading ? null : _reload,
                icon: const Icon(AppIcons.refresh, size: 18),
                label: const Text('Обновить'),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('${_logs.length} записей',
                    style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600, fontSize: 12)),
              ),
            ],
          ),
        ),
        // ─── Body ───
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _reload,
                  child: ListView(
                    padding: EdgeInsets.symmetric(horizontal: isMobile ? AppSpacing.md : AppSpacing.xl),
                    children: [
                      // ─── Branch-code history card ───
                      if (_codeHistory.isNotEmpty) ...[
                        _sectionHeader(context, AppIcons.qr_code, 'История смен кода филиалов', _codeHistory.length),
                        const SizedBox(height: AppSpacing.sm),
                        Card(
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                            side: BorderSide(color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
                          ),
                          child: Column(
                            children: _codeHistory.map((e) {
                              final at = DateTime.tryParse(e['changed_at'] ?? '') ?? DateTime.now();
                              return ListTile(
                                dense: true,
                                leading: const Icon(AppIcons.swap_horiz, color: AppColors.warning),
                                title: Row(
                                  children: [
                                    Text(e['old_code'] ?? '—',
                                        style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600, decoration: TextDecoration.lineThrough)),
                                    const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Icon(AppIcons.arrow_forward, size: 14)),
                                    Text(e['new_code'] ?? '—',
                                        style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w700, color: AppColors.primary)),
                                    const SizedBox(width: 10),
                                    Flexible(
                                      child: Text(_branchName(e['branch_id'] ?? ''),
                                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                                          overflow: TextOverflow.ellipsis),
                                    ),
                                  ],
                                ),
                                subtitle: Text('${_userName(e['changed_by'] ?? '')} • ${_formatAt(at)}'
                                    '${(e['reason'] ?? '').toString().isNotEmpty ? ' • ${e['reason']}' : ''}',
                                    style: const TextStyle(fontSize: 11)),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                      ],
                      // ─── Audit log feed ───
                      _sectionHeader(context, AppIcons.history, 'Журнал аудита', _logs.length),
                      const SizedBox(height: AppSpacing.sm),
                      if (_logs.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(AppSpacing.xxl),
                          child: Center(
                            child: Column(
                              children: [
                                Icon(AppIcons.history_toggle_off,
                                    size: 48, color: Colors.grey.shade400),
                                const SizedBox(height: AppSpacing.sm),
                                const Text('Записей нет', style: TextStyle(color: Colors.grey)),
                              ],
                            ),
                          ),
                        )
                      else
                        ..._logs.map((log) => _AuditLogTile(
                              log: log,
                              userName: _userName(log.performedBy),
                              branchName: _branchName(log.entityId),
                            )),
                      const SizedBox(height: AppSpacing.xxl),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _sectionHeader(BuildContext ctx, IconData icon, String title, int count) {
    return Row(
      children: [
        Icon(icon, size: 20, color: AppColors.primary),
        const SizedBox(width: 8),
        Text(title, style: ctx.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(width: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.grey.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text('$count', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }

  String _formatAt(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$d.$mo.$y $h:$m';
  }
}

class _AuditLogTile extends StatelessWidget {
  const _AuditLogTile({
    required this.log,
    required this.userName,
    required this.branchName,
  });

  final AuditLog log;
  final String userName;
  final String branchName;

  static const _actionIcons = {
    'branch.created': (AppIcons.add_business, AppColors.success),
    'branch.updated': (AppIcons.edit, AppColors.primary),
    'branch.archived': (AppIcons.archive, AppColors.warning),
    'branch.unarchived': (AppIcons.unarchive, AppColors.success),
    'account.created': (AppIcons.account_balance_wallet, AppColors.success),
    'account.updated': (AppIcons.edit, AppColors.primary),
    'account.archived': (AppIcons.archive, AppColors.warning),
    'account.unarchived': (AppIcons.unarchive, AppColors.success),
    'accounts.reordered': (AppIcons.swap_vert, AppColors.primary),
    'user.branches_set': (AppIcons.alt_route, AppColors.primary),
    'user.permissions_updated': (AppIcons.admin_panel_settings, AppColors.primary),
    'user.role_changed': (AppIcons.swap_horiz, AppColors.warning),
    'user.activated': (AppIcons.verified_user, AppColors.success),
    'user.deactivated': (AppIcons.block, AppColors.error),
    'user.profile_updated': (AppIcons.person_outline, AppColors.primary),
    'user.created': (AppIcons.person_add, AppColors.success),
  };

  String _formatAt(DateTime dt) {
    final mo = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$d.$mo ${dt.year} • $h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final style = _actionIcons[log.action] ?? (AppIcons.fiber_manual_record, Colors.grey);
    final icon = style.$1;
    final color = style.$2;
    final entityLabel = switch (log.entityType) {
      'branch' => 'Филиал: $branchName',
      'branch_account' => 'Счёт ${log.entityId.substring(0, 6.clamp(0, log.entityId.length))}…',
      'user' => 'Пользователь ${log.entityId.substring(0, 6.clamp(0, log.entityId.length))}…',
      _ => log.entityType,
    };

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: AppSpacing.xs),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        side: BorderSide(color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
      ),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        leading: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: color, size: 20),
        ),
        title: Text(log.action, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        subtitle: Text(
          '$entityLabel  •  ${_formatAt(log.createdAt)}  •  $userName',
          style: TextStyle(fontSize: 11,
              color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary),
        ),
        children: [
          if (log.details.isEmpty)
            const Text('— без деталей —', style: TextStyle(color: Colors.grey, fontSize: 12))
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: (isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.03)),
                borderRadius: BorderRadius.circular(6),
              ),
              child: SelectableText(
                _prettyJson(log.details),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  String _prettyJson(Map<String, dynamic> data) {
    final buf = StringBuffer();
    data.forEach((k, v) {
      buf.writeln('$k: $v');
    });
    return buf.toString().trim();
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// Permission presets (Кассир / Старший бухгалтер / Аналитик)
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

class _PermissionPreset {
  const _PermissionPreset(this.name, this.description, this.icon, this.color, this.perms);
  final String name;
  final String description;
  final IconData icon;
  final Color color;
  final AccountantPermissions perms;
}

const _kPermissionPresets = <_PermissionPreset>[
  _PermissionPreset(
    'Кассир',
    'Переводы, покупки, клиенты, просмотр леджера',
    AppIcons.point_of_sale,
    AppColors.secondary,
    AccountantPermissions(
      canTransfers: true,
      canPurchases: true,
      canManageTransfers: false,
      canManagePurchases: false,
      canBranchTopUp: false,
      canClients: true,
      canLedger: true,
      canAnalytics: false,
      canReports: false,
      canExchangeRates: false,
      canBranchesView: true,
    ),
  ),
  _PermissionPreset(
    'Старший бухгалтер',
    'Полное управление + аналитика + отчёты',
    AppIcons.calculate,
    AppColors.primary,
    AccountantPermissions(
      canTransfers: true,
      canPurchases: true,
      canManageTransfers: true,
      canManagePurchases: true,
      canBranchTopUp: true,
      canClients: true,
      canLedger: true,
      canAnalytics: true,
      canReports: true,
      canExchangeRates: true,
      canBranchesView: true,
    ),
  ),
  _PermissionPreset(
    'Аналитик',
    'Только просмотр: леджер, аналитика, отчёты',
    AppIcons.query_stats,
    AppColors.warning,
    AccountantPermissions(
      canTransfers: false,
      canPurchases: false,
      canManageTransfers: false,
      canManagePurchases: false,
      canBranchTopUp: false,
      canClients: false,
      canLedger: true,
      canAnalytics: true,
      canReports: true,
      canExchangeRates: false,
      canBranchesView: true,
    ),
  ),
  _PermissionPreset(
    'Только просмотр',
    'Минимум — только филиалы и курсы',
    AppIcons.visibility,
    Colors.grey,
    AccountantPermissions(
      canTransfers: false,
      canPurchases: false,
      canManageTransfers: false,
      canManagePurchases: false,
      canBranchTopUp: false,
      canClients: false,
      canLedger: false,
      canAnalytics: false,
      canReports: false,
      canExchangeRates: true,
      canBranchesView: true,
    ),
  ),
];

class _PermissionPresetPicker extends StatelessWidget {
  const _PermissionPresetPicker({required this.current, required this.onApply});
  final AccountantPermissions current;
  final ValueChanged<AccountantPermissions> onApply;

  int _activeIndex() {
    for (var i = 0; i < _kPermissionPresets.length; i++) {
      if (_kPermissionPresets[i].perms == current) return i;
    }
    return -1; // custom
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeIndex();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(AppIcons.tune, size: 16, color: AppColors.primary),
              const SizedBox(width: 6),
              const Text('Пресеты прав',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              Text(
                active == -1 ? 'Custom' : _kPermissionPresets[active].name,
                style: TextStyle(
                  fontSize: 11,
                  color: active == -1 ? Colors.grey : _kPermissionPresets[active].color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var i = 0; i < _kPermissionPresets.length; i++)
                _PresetChip(
                  preset: _kPermissionPresets[i],
                  selected: i == active,
                  onTap: () => onApply(_kPermissionPresets[i].perms),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            active == -1
                ? '✎ Кастом — права настраиваются вручную ниже'
                : _kPermissionPresets[active].description,
            style: const TextStyle(fontSize: 11, color: Colors.grey, fontStyle: FontStyle.italic),
          ),
        ],
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({required this.preset, required this.selected, required this.onTap});
  final _PermissionPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? preset.color.withValues(alpha: 0.12) : Colors.transparent,
          border: Border.all(
            color: selected ? preset.color : Colors.grey.withValues(alpha: 0.35),
            width: selected ? 1.5 : 1,
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(preset.icon, size: 14, color: selected ? preset.color : Colors.grey),
            const SizedBox(width: 5),
            Text(preset.name,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? preset.color : null,
                )),
          ],
        ),
      ),
    );
  }
}
