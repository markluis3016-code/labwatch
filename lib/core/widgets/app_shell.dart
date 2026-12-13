import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/alerts/data/energy_watcher.dart';
import '../../features/authentication/data/auth_repository.dart';
import '../../features/notifications/data/notification_repository.dart';
import '../../shared/models/app_user.dart';
import '../theme/app_theme.dart';
import 'labwatch_logo.dart';
import 'ui_kit.dart';

/// Responsive application shell:
/// - Desktop/tablet (wide): collapsible sidebar with organized sections.
/// - Mobile: navigation drawer for full access and a compact top app bar.
/// Preserves existing routes and role-based navigation permissions.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  bool _collapsed = false;

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider).valueOrNull;
    final unread = ref.watch(unreadNotificationCountProvider);
    final items = _itemsFor(user);
    final sections = _sectionsFor(items);
    final location = GoRouterState.of(context).matchedLocation;
    final selectedIndex = _selectedIndex(items, location);
    final currentItem =
        selectedIndex >= 0 ? items[selectedIndex] : items.firstOrNull;

    void navigate(_NavItem item) {
      if (Scaffold.maybeOf(context)?.isDrawerOpen ?? false) {
        Navigator.of(context).pop();
      }
      context.go(item.path);
    }

    Future<void> signOut() async {
      final ok = await confirmAction(
        context,
        title: 'Sign out',
        message: 'End this session on this device?',
        confirmLabel: 'Sign out',
      );
      if (!ok) return;
      await ref.read(authRepositoryProvider).signOut();
    }

    return EnergyWatchRunner(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 960;
          final compactRail = constraints.maxWidth >= 960 && _collapsed;

          if (wide) {
            return Scaffold(
              body: Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeInOut,
                    width: compactRail ? 84 : 272,
                    child: _NavPanel(
                      user: user,
                      sections: sections,
                      selectedPath: currentItem?.path,
                      unread: unread,
                      collapsed: compactRail,
                      onNavigate: navigate,
                      onOpenNotifications: () => context.go('/notifications'),
                      onToggleCollapse: () =>
                          setState(() => _collapsed = !_collapsed),
                      onSignOut: signOut,
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      child: KeyedSubtree(
                        key: ValueKey(location),
                        child: widget.child,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          final mobileSections = [
            for (final section in sections)
              if (section.title != 'Account') section,
          ];

          return Scaffold(
            appBar: AppBar(
              titleSpacing: 4,
              title: Row(
                children: [
                  Icon(
                    currentItem?.selectedIcon ??
                        currentItem?.icon ??
                        Icons.dashboard_outlined,
                    size: 22,
                    color: currentItem?.color,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      currentItem?.label ?? 'Lab Watch',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              actions: location == '/schedule'
                  ? const <Widget>[]
                  : [
                      _NotificationsAction(
                        unread: unread,
                        onTap: () => context.go('/notifications'),
                      ),
                      IconButton(
                        tooltip: 'Account',
                        onPressed: () => _showAccountSheet(user: user),
                        icon: const Icon(Icons.person_outline),
                      ),
                    ],
            ),
            drawer: Drawer(
              width: 320,
              child: SafeArea(
                child: _NavPanel(
                  user: user,
                  sections: mobileSections,
                  selectedPath: currentItem?.path,
                  unread: unread,
                  collapsed: false,
                  inDrawer: true,
                  onNavigate: (item) {
                    Navigator.of(context).pop();
                    context.go(item.path);
                  },
                  onOpenNotifications: () {
                    Navigator.of(context).pop();
                    context.go('/notifications');
                  },
                  onSignOut: () async {
                    Navigator.of(context).pop();
                    await signOut();
                  },
                ),
              ),
            ),
            body: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: KeyedSubtree(
                key: ValueKey(location),
                child: widget.child,
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showAccountSheet({required AppUser? user}) async {
    if (user == null) {
      if (!mounted) return;
      context.go('/more');
      return;
    }

    final sheetContext = context;
    final action = await showModalBottomSheet<_AccountAction>(
      context: sheetContext,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _AccountSheet(user: user),
    );
    if (!mounted || action == null) return;

    switch (action) {
      case _AccountAction.editProfile:
        context.go('/more');
      case _AccountAction.settings:
        context.go('/settings');
      case _AccountAction.logout:
        final ok = await confirmAction(
          context,
          title: 'Sign out',
          message: 'End this session on this device?',
          confirmLabel: 'Sign out',
        );
        if (!ok || !mounted) return;
        await ref.read(authRepositoryProvider).signOut();
    }
  }

  static List<_NavItem> _itemsFor(AppUser? user) {
    if (user?.isAdmin == true) {
      return const [
        _dashboard,
        _labs,
        _schedule,
        _alerts,
        _users,
        _deviceMgmt,
        _activity,
        _settings,
        _more,
      ];
    }
    if (user?.isInstructor == true) {
      return const [
        _dashboard,
        _labs,
        _schedule,
        _alerts,
        _more,
      ];
    }
    if (user?.isStaff == true) {
      return const [
        _dashboard,
        _labs,
        _staffReservations,
        _alerts,
        _more,
      ];
    }
    return const [_dashboard, _more];
  }

  static List<_NavSection> _sectionsFor(List<_NavItem> items) {
    _NavItem? pick(String path) {
      for (final item in items) {
        if (item.path == path) return item;
      }
      return null;
    }

    final sectionDefs = <(String, List<String>)>[
      ('Overview', ['/dashboard']),
      ('Monitoring', ['/labs', '/schedule', '/alerts', '/activity']),
      ('Management', ['/admin/users', '/control', '/settings']),
      ('Account', ['/more']),
    ];

    final sections = <_NavSection>[];
    for (final def in sectionDefs) {
      final resolved = [
        for (final path in def.$2)
          if (pick(path) != null) pick(path)!,
      ];
      if (resolved.isNotEmpty) {
        sections.add(_NavSection(def.$1, resolved));
      }
    }
    return sections;
  }

  static int _selectedIndex(List<_NavItem> items, String location) {
    var best = -1;
    var bestLength = -1;
    for (var i = 0; i < items.length; i++) {
      final path = items[i].path;
      final matches = location == path || location.startsWith('$path/');
      if (matches && path.length > bestLength) {
        best = i;
        bestLength = path.length;
      }
    }
    return best >= 0 ? best : 0;
  }
}

class _NotificationsAction extends StatelessWidget {
  const _NotificationsAction({required this.unread, required this.onTap});
  final int unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bellIcon = unread <= 0
        ? const Icon(Icons.notifications_none_outlined)
        : Badge(
            offset: const Offset(-2, 2),
            label: Text(unread > 99 ? '99+' : '$unread'),
            child: const Icon(Icons.notifications_none_outlined),
          );
    return IconButton(
      tooltip: 'Notifications',
      onPressed: onTap,
      visualDensity: VisualDensity.compact,
      icon: bellIcon,
    );
  }
}

class _NavPanel extends StatelessWidget {
  const _NavPanel({
    required this.user,
    required this.sections,
    required this.selectedPath,
    required this.unread,
    required this.collapsed,
    required this.onNavigate,
    required this.onSignOut,
    this.onOpenNotifications,
    this.onToggleCollapse,
    this.inDrawer = false,
  });

  final AppUser? user;
  final List<_NavSection> sections;
  final String? selectedPath;
  final int unread;
  final bool collapsed;
  final bool inDrawer;
  final ValueChanged<_NavItem> onNavigate;
  final VoidCallback? onOpenNotifications;
  final VoidCallback? onToggleCollapse;
  final Future<void> Function() onSignOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Material(
      color: scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              collapsed ? 12 : 14,
              14,
              collapsed ? 12 : 8,
              10,
            ),
            child: Row(
              children: [
                if (collapsed)
                  const Expanded(
                    child: Center(child: LabWatchMark(size: 34)),
                  )
                else
                  const Expanded(
                    child: LabWatchLogo(markSize: 34, compact: true),
                  ),
                if (!collapsed && !inDrawer && onOpenNotifications != null)
                  _NotificationsAction(
                    unread: unread,
                    onTap: onOpenNotifications!,
                  ),
                if (!collapsed && onToggleCollapse != null)
                  IconButton(
                    tooltip: 'Collapse sidebar',
                    onPressed: onToggleCollapse,
                    icon: const Icon(Icons.chevron_left),
                  ),
              ],
            ),
          ),
          if (collapsed && !inDrawer && onOpenNotifications != null)
            _NotificationsAction(
              unread: unread,
              onTap: onOpenNotifications!,
            ),
          if (collapsed && onToggleCollapse != null)
            IconButton(
              tooltip: 'Expand sidebar',
              onPressed: onToggleCollapse,
              icon: const Icon(Icons.chevron_right),
            ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: EdgeInsets.symmetric(
                horizontal: collapsed ? 8 : 10,
                vertical: 10,
              ),
              children: [
                for (final section in sections) ...[
                  if (!collapsed)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                      child: Text(
                        section.title.toUpperCase(),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          letterSpacing: 0.8,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  for (final item in section.items)
                    _NavTile(
                      item: item,
                      selected: item.path == selectedPath,
                      collapsed: collapsed,
                      unread: unread,
                      onTap: () => onNavigate(item),
                    ),
                  const SizedBox(height: 6),
                ],
              ],
            ),
          ),
          if (!inDrawer) ...[
            const Divider(height: 1),
            _ProfileFooter(
              user: user,
              collapsed: collapsed,
              onSignOut: onSignOut,
            ),
          ],
        ],
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.item,
    required this.selected,
    required this.collapsed,
    required this.unread,
    required this.onTap,
  });

  final _NavItem item;
  final bool selected;
  final bool collapsed;
  final int unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final baseColor = item.color ?? scheme.onSurfaceVariant;
    final icon = Icon(
      selected ? item.selectedIcon : item.icon,
      color: baseColor,
    );
    final showBadge = item.path == '/notifications' && unread > 0;
    final leading = showBadge
        ? Badge(label: Text(unread > 99 ? '99+' : '$unread'), child: icon)
        : icon;

    final accent = item.color ?? scheme.primary;
    final bg = selected ? accent.withValues(alpha: 0.12) : Colors.transparent;
    final border =
        selected ? Border.all(color: accent.withValues(alpha: 0.35)) : null;

    if (collapsed) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Tooltip(
          message: item.label,
          waitDuration: const Duration(milliseconds: 400),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: 44,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(12),
                border: border,
              ),
              child: IconTheme(
                data: IconThemeData(
                  color: selected ? accent : accent.withValues(alpha: 0.85),
                ),
                child: Center(child: leading),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: border,
          ),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 20,
                decoration: BoxDecoration(
                  color: selected ? scheme.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 8),
              IconTheme(
                data: IconThemeData(
                  color: selected ? accent : accent.withValues(alpha: 0.85),
                ),
                child: leading,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? accent : scheme.onSurface,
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

class _ProfileFooter extends StatelessWidget {
  const _ProfileFooter({
    required this.user,
    required this.collapsed,
    required this.onSignOut,
  });

  final AppUser? user;
  final bool collapsed;
  final Future<void> Function() onSignOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final name = user?.displayName.isNotEmpty == true
        ? user!.displayName
        : (user?.email ?? 'Lab Watch');
    final role = user?.role.label ?? '';
    final initials = user?.initials ?? '?';

    if (collapsed) {
      return Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            Tooltip(
              message: '$name\n$role',
              child: CircleAvatar(
                radius: 17,
                backgroundColor: scheme.primary.withValues(alpha: 0.12),
                child: Text(
                  initials,
                  style: TextStyle(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            IconButton(
              tooltip: 'Sign out',
              onPressed: () => onSignOut(),
              icon: Icon(Icons.logout, color: scheme.error),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: scheme.primary.withValues(alpha: 0.12),
            child: Text(
              initials,
              style: TextStyle(
                color: scheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  role,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Sign out',
            onPressed: () => onSignOut(),
            icon: Icon(Icons.logout_rounded, color: scheme.error),
          ),
        ],
      ),
    );
  }
}

class _NavItem {
  const _NavItem(
    this.path,
    this.icon,
    this.selectedIcon,
    this.label, {
    this.color,
  });

  final String path;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final Color? color;
}

class _NavSection {
  const _NavSection(this.title, this.items);
  final String title;
  final List<_NavItem> items;
}

extension<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

enum _AccountAction { editProfile, settings, logout }

class _AccountSheet extends StatelessWidget {
  const _AccountSheet({required this.user});

  final AppUser user;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final name = user.displayName.isNotEmpty ? user.displayName : user.email;
    final initials = user.initials.isNotEmpty ? user.initials : '?';

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: scheme.primary.withValues(alpha: 0.12),
                child: Text(
                  initials,
                  style: TextStyle(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                    fontSize: 18,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      user.email,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _RoleBadge(role: user.role.label),
                        if (!user.isActive)
                          _RoleBadge(
                            role: user.status.label,
                            color: scheme.error,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.manage_accounts_outlined),
            title: const Text('Edit profile'),
            subtitle: const Text('Name and contact information'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                Navigator.of(context).pop(_AccountAction.editProfile),
          ),
          if (user.isAdmin)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Settings'),
              subtitle: const Text('System and lab configuration'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).pop(_AccountAction.settings),
            ),
          const Divider(height: 1),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.logout_rounded, color: scheme.error),
            title: Text(
              'Log out',
              style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600),
            ),
            subtitle: const Text('End this session on this device'),
            onTap: () => Navigator.of(context).pop(_AccountAction.logout),
          ),
        ],
      ),
    );
  }
}

class _RoleBadge extends StatelessWidget {
  const _RoleBadge({required this.role, this.color});

  final String role;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = color ?? scheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tint.withValues(alpha: 0.25)),
      ),
      child: Text(
        role,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: tint,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}

const _dashboard = _NavItem(
  '/dashboard',
  Icons.dashboard_outlined,
  Icons.dashboard_rounded,
  'Dashboard',
  color: AppColors.royal,
);
const _labs = _NavItem(
  '/labs',
  Icons.science_outlined,
  Icons.science_rounded,
  'Laboratories',
  color: AppColors.info,
);
const _alerts = _NavItem(
  '/alerts',
  Icons.warning_amber_outlined,
  Icons.warning_amber_rounded,
  'Alerts',
  color: AppColors.warning,
);
const _schedule = _NavItem(
  '/schedule',
  Icons.event_note_outlined,
  Icons.event_note_rounded,
  'Reservations',
  color: AppColors.success,
);
const _staffReservations = _NavItem(
  '/schedule',
  Icons.event_available_outlined,
  Icons.event_available_rounded,
  'Approved Reservations',
  color: AppColors.success,
);
const _activity = _NavItem(
  '/activity',
  Icons.history_rounded,
  Icons.history_rounded,
  'Activity',
  color: Color(0xFF7C3AED),
);
const _users = _NavItem(
  '/admin/users',
  Icons.manage_accounts_outlined,
  Icons.manage_accounts_rounded,
  'User management',
  color: AppColors.royal,
);
const _deviceMgmt = _NavItem(
  '/control',
  Icons.devices_other_outlined,
  Icons.devices_other_rounded,
  'IoT devices',
  color: Color(0xFF0F766E),
);
const _settings = _NavItem(
  '/settings',
  Icons.settings_outlined,
  Icons.settings_rounded,
  'System settings',
  color: Color(0xFF475569),
);
const _more = _NavItem(
  '/more',
  Icons.person_outline,
  Icons.person_rounded,
  'Account',
  color: AppColors.royal,
);
