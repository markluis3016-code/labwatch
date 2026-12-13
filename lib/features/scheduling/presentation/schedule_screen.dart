import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/status_colors.dart';
import '../../../core/widgets/ui_kit.dart';
import '../../../shared/errors/app_failure.dart';
import '../../../shared/errors/firestore_errors.dart';
import '../../../shared/models/app_user.dart';
import '../../../shared/models/lab.dart';
import '../../../shared/models/reservation.dart';
import '../../authentication/data/auth_repository.dart';
import '../../labs/data/lab_repository.dart';
import '../domain/laboratory_availability.dart';
import '../data/reservation_repository.dart';
import '../domain/subject.dart';
import 'package:labwatch/core/widgets/app_icons.dart';

class ScheduleScreen extends ConsumerStatefulWidget {
  const ScheduleScreen({this.preselectedLabId, super.key});

  final String? preselectedLabId;

  @override
  ConsumerState<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends ConsumerState<ScheduleScreen> {
  late DateTime _visibleMonth;
  late DateTime _selectedDay;
  String? _labFilter;
  bool _showAllHistory = false;
  final ScrollController _scrollController = ScrollController();
  bool _didAutoScroll = false;
  final GlobalKey _autoScrollTargetKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedDay = _dayOf(now);
    _visibleMonth = DateTime(now.year, now.month);
    _labFilter = widget.preselectedLabId;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }



  static DateTime _dayOf(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  void _shiftSelectedDay(int deltaDays) {
    setState(() {
      _selectedDay = _dayOf(_selectedDay.add(Duration(days: deltaDays)));
      _visibleMonth = DateTime(_selectedDay.year, _selectedDay.month);
      _didAutoScroll = false;
    });
  }

  Future<void> _pickSelectedDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDay,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      helpText: 'Select day',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDay = _dayOf(picked);
      _visibleMonth = DateTime(_selectedDay.year, _selectedDay.month);
      _didAutoScroll = false;
    });
  }

  static String _range(DateTime start, DateTime end) {
    final date = DateFormat('yyyy-MM-dd').format(start);
    final from = DateFormat('HH:mm').format(start);
    final to = DateFormat('HH:mm').format(end);
    return '$date $from–$to';
  }

  Future<void> _run(
    Future<void> Function() action, {
    required String success,
  }) async {
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(success)));
    } on AppFailure catch (failure) {
      if (!mounted) return;
      _error(failure.message);
    } catch (_) {
      if (!mounted) return;
      _error('Could not complete the request. Try again.');
    }
  }

  void _error(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Theme.of(context).colorScheme.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider).valueOrNull;
    final labsAsync = ref.watch(labsProvider);
    final labs = labsAsync.valueOrNull ?? const <Lab>[];
    final labsById = ref.watch(labsByIdProvider);
    final isAdmin = user?.isAdmin == true;
    final isStaff = user?.isStaff == true;
    final isInstructor = user?.isInstructor == true;

    final reservationsAsync = ref.watch(monthReservationsProvider(_visibleMonth));



    final title = isAdmin
        ? 'Reservation management'
        : isStaff
            ? 'Approved reservations'
            : 'Reservations';
    final subtitle = isAdmin
        ? 'Review instructor requests, check conflicts, and approve or reject laboratory reservations.'
        : isStaff
            ? 'View approved laboratory reservations for your assigned laboratories. Staff cannot create or approve reservations.'
            : 'Submit laboratory reservation requests and track approval status.';

    final shellHandlesChrome = Scaffold.maybeOf(context)?.hasDrawer ?? false;
    final reserveAction = (isInstructor || isAdmin)
        ? FilledButton.icon(
            onPressed: () => _openReservationForm(user, labs),
            icon: const Icon(AppIcons.add, size: 18),
            label: Text(isInstructor ? 'Request reservation' : 'Reserve'),
          )
        : null;

    final body = reservationsAsync.when(
      loading: () => const LoadingState(label: 'Loading reservations...'),
      error: (error, _) {
        // Keep technical details in debug logs only. The FirebaseException
        // message may include a composite-index creation link:
        // https://console.firebase.google.com/.../firestore/indexes?create_composite=...
        if (kDebugMode) {
          debugPrint('[Schedule] reservations load failed: $error');
          debugPrint(
            '[Schedule] query=monthReservationsProvider collection=reservations '
            'where startAt >= ${DateTime(_visibleMonth.year, _visibleMonth.month)} '
            'and startAt < ${DateTime(_visibleMonth.year, _visibleMonth.month + 1)} '
            'orderBy=startAt limit=500 '
            'uid=${user?.uid} role=${user?.role.name} status=${user?.status.name}',
          );
          final msg = error.toString();
          final match =
              RegExp(r'https://console\.firebase\.google\.com/\S+')
                  .firstMatch(msg);
          if (match != null) {
            debugPrint('[Schedule] Create Firestore index: ${match.group(0)}');
          }
        }
        final view = describeFirestoreLoadError(
          error,
          resource: 'reservations',
        );
        return ErrorState(
          title: view.title,
          message: view.message,
          onRetry: () {
            ref.invalidate(labsProvider);
            ref.invalidate(reservationsProvider);
            ref.invalidate(approvedReservationsProvider);
            ref.invalidate(myReservationsProvider);
            ref.invalidate(monthReservationsProvider(_visibleMonth));
          },
        );
      },
      data: (reservations) {
        final now = DateTime.now();
        final today = _dayOf(now);
        final visible = reservations.where((reservation) {
          final matchesLab = _labFilter == null || reservation.labId == _labFilter;
          if (!matchesLab) return false;
          if (isStaff) return reservation.status == ReservationStatus.approved;
          if (_showAllHistory) return true;
          return reservation.status.isUpcoming && !reservation.endAt.isBefore(today);
        }).toList()
          ..sort((a, b) {
            final byDay = _dayOf(a.startAt).compareTo(_dayOf(b.startAt));
            return byDay != 0 ? byDay : a.startAt.compareTo(b.startAt);
          });

        final pendingRequests = isAdmin
            ? (reservations
                .where((reservation) =>
                    reservation.status == ReservationStatus.pending &&
                    (_labFilter == null || reservation.labId == _labFilter))
                .toList()
              ..sort((a, b) => a.startAt.compareTo(b.startAt)))
            : const <Reservation>[];


        final grouped = <DateTime, List<Reservation>>{};
        for (final reservation in visible) {
          final day = _dayOf(reservation.startAt);
          (grouped[day] ??= <Reservation>[]).add(reservation);
        }
        final days = grouped.keys.toList()..sort();

        final viewingCurrentMonth =
            _visibleMonth.year == today.year && _visibleMonth.month == today.month;
        final viewingSelectedDay = _selectedDay.year == _visibleMonth.year &&
            _selectedDay.month == _visibleMonth.month;
        DateTime? autoScrollDay;
        if (days.isNotEmpty) {
          DateTime target;
          if (viewingSelectedDay) {
            target = _selectedDay;
          } else if (viewingCurrentMonth) {
            target = today;
          } else {
            target = days.first;
          }
          // Pick target day if present, else next day with reservations, else last.
          autoScrollDay = days.last;
          for (final day in days) {
            if (!day.isBefore(target)) {
              autoScrollDay = day;
              break;
            }
          }
        }

        // Flat agenda items for ListView.builder (date headers + reservation rows).
        final agendaItems = <Object>[];
        for (final day in days) {
          agendaItems.add(day);
          agendaItems.addAll(grouped[day]!);
        }

        if (!_didAutoScroll && autoScrollDay != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _didAutoScroll) return;
            final ctx = _autoScrollTargetKey.currentContext;
            if (ctx != null) {
              Scrollable.ensureVisible(
                ctx,
                duration: const Duration(milliseconds: 250),
                alignment: 0.1,
              );
              _didAutoScroll = true;
            }
          });
        }

        return ListView(
          controller: _scrollController,
          children: [
            Text(
              subtitle,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 16),
            if (isAdmin) ...[
              SectionCard(
                title: 'Pending reservation requests',
                subtitle: pendingRequests.isEmpty
                    ? 'No pending instructor requests right now.'
                    : '${pendingRequests.length} request(s) waiting for admin approval.',
                child: pendingRequests.isEmpty
                    ? const EmptyState(
                        icon: AppIcons.eventAvailable,
                        title: 'No pending requests',
                        message:
                            'When an instructor submits a reservation, it will appear here for approval.',
                      )
                    : Column(
                        children: [
                          for (final reservation in pendingRequests.take(10))
                            _ReservationTile(
                              reservation: reservation,
                              labName: labsById[reservation.labId]?.displayName ??
                                  reservation.labName,
                              user: user,
                              onApprove: () => _approve(reservation, user!),
                              onReject: () => _reject(reservation, user!),
                              onCancel: _canCancel(reservation, user)
                                  ? () => _confirmCancel(reservation, user!)
                                  : null,
                            ),
                          if (pendingRequests.length > 10)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                'Showing 10 of ${pendingRequests.length} pending requests.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: 14),
            ],
            SectionCard(
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Previous day',
                    onPressed: () => _shiftSelectedDay(-1),
                    icon: const Icon(AppIcons.chevronLeft),
                  ),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _pickSelectedDay,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(AppIcons.calendar, size: 18),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                DateFormat.yMMMMEEEEd().format(_selectedDay),
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next day',
                    onPressed: () => _shiftSelectedDay(1),
                    icon: const Icon(AppIcons.chevronRight),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      final todayNow = _dayOf(DateTime.now());
                      _selectedDay = todayNow;
                      _visibleMonth = DateTime(todayNow.year, todayNow.month);
                      _didAutoScroll = false;
                    }),
                    child: const Text('Today'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SectionCard(
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 240,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Laboratory filter',
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String?>(
                          value: _labFilter,
                          isExpanded: true,
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('All laboratories'),
                            ),
                            for (final lab in labs)
                              DropdownMenuItem<String?>(
                                value: lab.id,
                                child: Text(
                                  lab.displayName,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) => setState(() {
                            _labFilter = value;
                            _didAutoScroll = false;
                          }),
                        ),
                      ),
                    ),
                  ),
                  if (!isStaff)
                    FilterChip(
                      label: const Text('Show past and cancelled'),
                      selected: _showAllHistory,
                      onSelected: (value) => setState(() {
                        _showAllHistory = value;
                        _didAutoScroll = false;
                      }),
                    ),
                  if (isStaff)
                    const StatusPill(
                      label: 'Approved only',
                      color: AppColors.success,
                      dense: true,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (visible.isEmpty)
              SectionCard(
                child: EmptyState(
                  icon: AppIcons.eventAvailable,
                  title: isStaff ? 'No approved reservations' : 'Nothing scheduled',
                  message: isStaff
                      ? 'Approved reservations for your assigned laboratories will appear here.'
                      : isInstructor
                          ? 'No reservations for this month. Request a reservation to get started.'
                          : 'No reservations match this month and filter.',
                  action: isStaff
                      ? null
                      : FilledButton.icon(
                          onPressed: () => _openReservationForm(user, labs),
                          icon: const Icon(AppIcons.add, size: 18),
                          label: Text(isInstructor ? 'New reservation request' : 'New reservation'),
                        ),
                ),
              )
            else
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: agendaItems.length,
                itemBuilder: (context, index) {
                  final item = agendaItems[index];
                  if (item is DateTime) {
                    final dayReservations = grouped[item] ?? const <Reservation>[];
                    final isAutoTarget = item == autoScrollDay;
                    return Container(
                      key: isAutoTarget ? _autoScrollTargetKey : null,
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              DateFormat.yMMMMEEEEd().format(item),
                              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                            ),
                          ),
                          StatusPill(
                            label: '${dayReservations.length} reservation${dayReservations.length == 1 ? '' : 's'}',
                            color: AppColors.royal,
                            dense: true,
                          ),
                        ],
                      ),
                    );
                  }

                  final reservation = item as Reservation;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _ReservationTile(
                      reservation: reservation,
                      labName: labsById[reservation.labId]?.displayName ??
                          reservation.labName,
                      user: user,
                      onApprove: isAdmin && reservation.status == ReservationStatus.pending
                          ? () => _approve(reservation, user!)
                          : null,
                      onReject: isAdmin && reservation.status == ReservationStatus.pending
                          ? () => _reject(reservation, user!)
                          : null,
                      onCancel: _canCancel(reservation, user)
                          ? () => _confirmCancel(reservation, user!)
                          : null,
                      onComplete: isAdmin &&
                              reservation.status == ReservationStatus.approved &&
                              reservation.endAt.isBefore(DateTime.now())
                          ? () => _run(
                                () => ref
                                    .read(reservationRepositoryProvider)
                                    .complete(reservation, user!),
                                success: 'Reservation completed.',
                              )
                          : null,
                      onInspect: !isStaff
                          ? () => context.go(
                                '/inspections/new?lab='
                                '&type=before&reservation=',
                              )
                          : null,
                    ),
                  );
                },
              ),            const SizedBox(height: 8),
            InfoBanner(
              text: isAdmin
                  ? 'Pending instructor requests can be approved or rejected here. Approved and pending bookings block the slot; rejected, cancelled and completed bookings release it.'
                  : 'Approved and pending bookings block the slot. Rejected, cancelled and completed bookings release it.',
              icon: AppIcons.lock,
            ),
          ],
        );
      },
    );
    return Scaffold(
      appBar: shellHandlesChrome
          ? null
          : AppBar(
              title: Text(title),
              actions: [
                if (reserveAction != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: reserveAction,
                  ),
              ],
            ),
      floatingActionButton: shellHandlesChrome ? reserveAction : null,
      body: PageBody(child: body),
    );
  }

  bool _canCancel(Reservation reservation, AppUser? user) {
    if (user == null) return false;
    if (reservation.status == ReservationStatus.completed ||
        reservation.status == ReservationStatus.cancelled ||
        reservation.status == ReservationStatus.rejected) {
      return false;
    }
    if (user.isAdmin) return true;
    if (user.isInstructor && reservation.instructorId == user.uid) {
      return reservation.status == ReservationStatus.pending;
    }
    return false;
  }

  Future<void> _confirmCancel(Reservation reservation, AppUser user) async {
    final ok = await confirmAction(
      context,
      title: 'Cancel reservation',
      message: 'Cancel "${reservation.title}"? The slot becomes available to others.',
      confirmLabel: 'Cancel reservation',
      destructive: true,
    );
    if (!ok) return;
    await _run(
      () => ref.read(reservationRepositoryProvider).cancel(reservation, user),
      success: 'Reservation cancelled.',
    );
  }

  Future<void> _approve(Reservation reservation, AppUser user) async {
    final repo = ref.read(reservationRepositoryProvider);
    final overlaps = await repo.findOverlappingPending(
      labId: reservation.labId,
      start: reservation.startAt,
      end: reservation.endAt,
      ignoreId: reservation.id,
    );
    if (!mounted) return;
    final warning = overlaps.isEmpty
        ? ''
        : '\n\nWarning: ${overlaps.length} other pending request(s) overlap this slot. Approving this request will still block the slot and conflicting requests should be rejected.';
    final ok = await confirmAction(
      context,
      title: 'Approve reservation',
      message:
          'Approve ${reservation.instructorName} for ${reservation.labName} (${_range(reservation.startAt, reservation.endAt)})?$warning',
      confirmLabel: 'Approve',
    );
    if (!ok) return;
    await _run(
      () => repo.approve(reservation, user),
      success: 'Reservation approved.',
    );
  }

  Future<void> _reject(Reservation reservation, AppUser user) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Reject reservation'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          maxLength: 300,
          decoration: const InputDecoration(
            labelText: 'Reason for rejection *',
            hintText: 'Explain why the request was rejected',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (reason == null) return;
    if (reason.trim().isEmpty) {
      _error('Please provide a reason when rejecting a reservation.');
      return;
    }
    await _run(
      () => ref
          .read(reservationRepositoryProvider)
          .reject(reservation, user, reason: reason),
      success: 'Reservation rejected.',
    );
  }

  Future<void> _openReservationForm(AppUser? user, List<Lab> labs) async {
    if (user == null) return;
    if (labs.isEmpty) {
      _error('No laboratories exist yet. Ask an administrator to add one.');
      return;
    }
    final reserveable = labs.where((lab) => lab.status.canBeReserved).toList();
    if (reserveable.isEmpty) {
      _error('No laboratories are available for reservation right now.');
      return;
    }
    final result = await showDialog<_ReservationDraft>(
      context: context,
      builder: (_) => _ReservationDialog(
        labs: labs,
        preselectedLabId: _labFilter,
        initialDay: DateTime.now(),
        actor: user,
      ),
    );
    if (result == null) return;
    try {
      await ref.read(reservationRepositoryProvider).create(
            lab: result.lab,
            actor: user,
            start: result.start,
            end: result.end,
            title: result.title,
            purpose: result.purpose,
            remarks: result.remarks,
            subjectId: result.subjectId,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            user.isInstructor
                ? 'Reservation submitted for approval.'
                : 'Reservation created.',
          ),
        ),
      );
      final day = _dayOf(result.start);
      setState(() {
        _visibleMonth = DateTime(day.year, day.month);
        _didAutoScroll = false;
      });
      ref.invalidate(monthReservationsProvider(_visibleMonth));
    } on AppFailure catch (failure) {
      if (mounted) _error(failure.message);
    } catch (_) {
      if (mounted) _error('Could not create the reservation. Try again.');
    }
  }
}

class _ReservationTile extends StatelessWidget {
  const _ReservationTile({
    required this.reservation,
    required this.labName,
    required this.user,
    this.onApprove,
    this.onReject,
    this.onCancel,
    this.onComplete,
    this.onInspect,
  });

  final Reservation reservation;
  final String labName;
  final AppUser? user;
  final VoidCallback? onApprove;
  final VoidCallback? onReject;
  final VoidCallback? onCancel;
  final VoidCallback? onComplete;
  final VoidCallback? onInspect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 52,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: reservation.status.color.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      children: [
                        Text(
                          DateFormat.Hm().format(reservation.startAt),
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          DateFormat.Hm().format(reservation.endAt),
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          reservation.title,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            labName,
                            reservation.instructorName,
                          ].where((part) => part.trim().isNotEmpty).join(' · '),
                          style: theme.textTheme.bodySmall,
                        ),
                        if (reservation.purpose.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            reservation.purpose,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        if (reservation.remarks.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Remarks: ${reservation.remarks}',
                            style: theme.textTheme.bodySmall,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        if (reservation.rejectionReason.trim().isNotEmpty &&
                            reservation.status == ReservationStatus.rejected) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Reason: ${reservation.rejectionReason}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: AppColors.critical,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ] else if (reservation.decisionNote?.trim().isNotEmpty == true) ...[
                          const SizedBox(height: 4),
                          Text(
                            reservation.decisionNote!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ],
                        if (reservation.reviewerName?.trim().isNotEmpty == true) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Reviewed by ${reservation.reviewerName}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusPill(
                    label: reservation.status.label,
                    color: reservation.status.color,
                    icon: reservation.status.icon,
                    dense: true,
                  ),
                ],
              ),
              if (onApprove != null ||
                  onReject != null ||
                  onCancel != null ||
                  onComplete != null ||
                  onInspect != null) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    if (onApprove != null)
                      FilledButton.icon(
                        onPressed: onApprove,
                        icon: const Icon(AppIcons.check, size: 17),
                        label: const Text('Approve'),
                      ),
                    if (onReject != null)
                      OutlinedButton.icon(
                        onPressed: onReject,
                        icon: const Icon(AppIcons.close, size: 17),
                        label: const Text('Reject'),
                      ),
                    if (onCancel != null)
                      TextButton.icon(
                        onPressed: onCancel,
                        icon: const Icon(AppIcons.eventBusy, size: 17),
                        label: const Text('Cancel'),
                      ),
                    if (onComplete != null)
                      TextButton.icon(
                        onPressed: onComplete,
                        icon: const Icon(AppIcons.doneAll, size: 17),
                        label: const Text('Complete'),
                      ),
                    if (onInspect != null &&
                        reservation.status == ReservationStatus.approved)
                      TextButton.icon(
                        onPressed: onInspect,
                        icon: const Icon(AppIcons.inspection, size: 17),
                        label: const Text('Inspect'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AvailabilitySection extends StatelessWidget {
  const _AvailabilitySection({
    required this.slotLabel,
    required this.loading,
    required this.error,
    required this.endAfterStart,
    required this.items,
    required this.selectedLabId,
    required this.onRetry,
    required this.onSelect,
  });

  final String slotLabel;
  final bool loading;
  final String? error;
  final bool endAfterStart;
  final List<LabAvailability> items;
  final String selectedLabId;
  final VoidCallback onRetry;
  final ValueChanged<LabAvailability> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final vacantCount = items.where((i) => i.status == LabAvailabilityStatus.vacant).length;

    Widget body;
    if (!endAfterStart) {
      body = Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          'End time must be after start time',
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error),
        ),
      );
    } else if (loading) {
      body = const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    } else if (error != null) {
      body = Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.error_outline, color: scheme.error, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(error!, style: theme.textTheme.bodySmall)),
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      );
    } else {
      body = ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 180),
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: items.length,
          separatorBuilder: (context, index) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final item = items[index];
            final selected = item.lab.id == selectedLabId;
            final (label, color) = switch (item.status) {
              LabAvailabilityStatus.vacant => ('Vacant', AppColors.success),
              LabAvailabilityStatus.pendingRequest => ('Pending request', AppColors.warning),
              LabAvailabilityStatus.reserved => ('Reserved', AppColors.critical),
              LabAvailabilityStatus.unavailable => ('Unavailable', scheme.outline),
            };
            final detail = switch (item.status) {
              LabAvailabilityStatus.reserved => () {
                  final r = item.overlappingReservation;
                  if (r == null) return 'Reserved for this slot';
                  final s = DateFormat('h:mm a').format(r.startAt);
                  final e = DateFormat('h:mm a').format(r.endAt);
                  return 'Reserved $s - $e';
                }(),
              LabAvailabilityStatus.pendingRequest => 'Another request is waiting for this slot',
              LabAvailabilityStatus.vacant => 'Available for this slot',
              LabAvailabilityStatus.unavailable => item.lab.status.label,
            };
            return InkWell(
              onTap: () => onSelect(item),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  border: selected ? Border.all(color: scheme.primary, width: 1) : null,
                  color: selected ? scheme.primary.withValues(alpha: 0.04) : null,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            [
                              item.lab.displayName,
                              if (item.lab.number.isNotEmpty) 'Lab ${item.lab.number}',
                            ].join(' - '),
                            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 2),
                          Text(detail, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(label: label, color: color, dense: true),
                  ],
                ),
              ),
            );
          },
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
        color: scheme.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Laboratory availability', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(slotLabel, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                if (endAfterStart && !loading && error == null)
                  Text(
                    '$vacantCount of ${items.length} laboratories vacant',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          body,
        ],
      ),
    );
  }
}

class _ReservationDraft {
  const _ReservationDraft({
    required this.lab,
    required this.start,
    required this.end,
    required this.title,
    required this.purpose,
    required this.remarks,
    this.subjectId = '',
  });

  final Lab lab;
  final DateTime start;
  final DateTime end;
  final String title;
  final String purpose;
  final String remarks;
  final String subjectId;
}

class _ReservationDialog extends StatefulWidget {
  const _ReservationDialog({
    required this.labs,
    required this.preselectedLabId,
    required this.initialDay,
    required this.actor,
  });

  final List<Lab> labs;
  final String? preselectedLabId;
  final DateTime initialDay;
  final AppUser actor;

  @override
  State<_ReservationDialog> createState() => _ReservationDialogState();
}

class _ReservationDialogState extends State<_ReservationDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _purpose;
  late final TextEditingController _remarks;
  late final TextEditingController _otherSubject;
  late String _labId;
  String? _subjectId;
  late DateTime _day;
  TimeOfDay _start = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _end = const TimeOfDay(hour: 9, minute: 0);
  String? _error;
  final _availabilityService = const LaboratoryAvailabilityService();
  StreamSubscription<List<Reservation>>? _availabilitySub;
  List<Reservation> _activeReservations = const [];
  bool _availabilityLoading = true;
  String? _availabilityError;

  @override
  void initState() {
    super.initState();
    _purpose = TextEditingController();
    _remarks = TextEditingController();
    _otherSubject = TextEditingController();
    _day = widget.initialDay;
    final available = widget.labs.where((lab) => lab.status.canBeReserved);
    final preferred = widget.preselectedLabId;
    _labId = preferred != null &&
            available.any((lab) => lab.id == preferred)
        ? preferred
        : available.isNotEmpty
            ? available.first.id
            : '';
    _listenAvailability();
  }

  void _listenAvailability() {
    _availabilitySub?.cancel();
    setState(() {
      _availabilityLoading = true;
      _availabilityError = null;
    });
    _availabilitySub = ReservationRepository.watchAvailabilityCandidatesStatic().listen(
      (items) {
        if (!mounted) return;
        setState(() {
          _activeReservations = items;
          _availabilityLoading = false;
          _availabilityError = null;
        });
      },
      onError: (Object error) {
        if (kDebugMode) {
          debugPrint('[ReservationDialog] availability load failed: $error');
          debugPrint(
            '[ReservationDialog] query=watchAvailabilityCandidatesStatic '
            'collection=reservations where status in [approved,pending] limit=500',
          );
        }
        if (!mounted) return;
        setState(() {
          _availabilityLoading = false;
          _availabilityError = describeFirestoreLoadError(
            error,
            resource: 'reservation availability',
          ).message;
        });
      },
    );
  }

  @override
  void dispose() {
    _availabilitySub?.cancel();
    _purpose.dispose();
    _remarks.dispose();
    _otherSubject.dispose();
    super.dispose();
  }

  DateTime get _startAt => DateTime(
        _day.year,
        _day.month,
        _day.day,
        _start.hour,
        _start.minute,
      );

  DateTime get _endAt => DateTime(
        _day.year,
        _day.month,
        _day.day,
        _end.hour,
        _end.minute,
      );
  bool get _endAfterStart => _endAt.isAfter(_startAt);

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 180)),
    );
    if (picked != null) setState(() => _day = picked);
  }

  List<LabAvailability> get _availabilityItems {
    if (!_endAfterStart) return const [];
    return _availabilityService.evaluate(
      labs: widget.labs,
      reservations: _activeReservations,
      selectedStart: _startAt,
      selectedEnd: _endAt,
    );
  }

  LabAvailability? get _selectedLabAvailability {
    final items = _availabilityItems;
    for (final item in items) {
      if (item.lab.id == _labId) return item;
    }
    return null;
  }

  bool get _selectedLabBlocked =>
      _selectedLabAvailability?.status == LabAvailabilityStatus.reserved ||
      _selectedLabAvailability?.status == LabAvailabilityStatus.unavailable;

  String _slotLabel() {
    final date = DateFormat('MMM d, y').format(_day);
    final start = DateFormat('h:mm a').format(_startAt);
    final end = DateFormat('h:mm a').format(_endAt);
return '$date - $start to $end';
  }

  Future<void> _pickTime({required bool isStart}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? _start : _end,
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _start = picked;
        if (_endAt.isBefore(_startAt) || _endAt == _startAt) {
          _end = TimeOfDay(hour: (picked.hour + 1) % 24, minute: picked.minute);
        }
      } else {
        _end = picked;
      }
    });
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final lab = widget.labs.firstWhere((item) => item.id == _labId);
    final selected = reservationSubjects.firstWhere(
      (item) => item.id == _subjectId,
      orElse: () => reservationSubjects.last,
    );
    final isOther = _subjectId == reservationOtherSubjectId;
    final subjectTitle = isOther ? _otherSubject.text.trim() : selected.name;
    final error = ReservationValidator.validateWindow(
      start: _startAt,
      end: _endAt,
      now: DateTime.now(),
    );
    final details = ReservationValidator.validateDetails(
      title: subjectTitle,
      purpose: _purpose.text,
      labId: _labId,
      remarks: _remarks.text,
    );
    final message = error ?? details;
    if (message != null) {
      setState(() => _error = message);
      return;
    }
    Navigator.of(context).pop(
      _ReservationDraft(
        lab: lab,
        start: _startAt,
        end: _endAt,
        title: subjectTitle,
        purpose: _purpose.text,
        remarks: _remarks.text,
        subjectId: _subjectId ?? '',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reserveable =
        widget.labs.where((lab) => lab.status.canBeReserved).toList();
    final theme = Theme.of(context);

    return AlertDialog(
      title: const Text('New reservation'),
      content: SizedBox(
        width: 520,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _labId.isEmpty ? null : _labId,
                  decoration: const InputDecoration(
                    labelText: 'Laboratory *',
                    prefixIcon: Icon(AppIcons.lab),
                  ),
                  items: [
                    for (final lab in reserveable)
                      DropdownMenuItem(
                        value: lab.id,
                        child: Text(
                          [
                            lab.displayName,
                            if (lab.number.isNotEmpty) 'Lab ${lab.number}',
                          ].join(' · '),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  validator: (value) =>
                      value == null ? 'Choose a laboratory.' : null,
                  onChanged: (value) {
                    if (value != null) setState(() => _labId = value);
                  },
                ),
                if (_selectedLabBlocked) ...[
                  const SizedBox(height: 8),
                  Text(
                    _selectedLabAvailability?.status == LabAvailabilityStatus.unavailable
                        ? 'This laboratory is unavailable. Choose another laboratory.'
                        : 'This laboratory is reserved for the selected time. Choose another slot or laboratory.',
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _subjectId,
                  decoration: const InputDecoration(
                    labelText: 'Subject *',
                    hintText: 'Select a subject',
                    prefixIcon: Icon(Icons.menu_book_outlined),
                  ),
                  items: [
                    for (final subject in reservationSubjects)
                      DropdownMenuItem<String>(
                        value: subject.id,
                        child: Text(subject.name),
                      ),
                  ],
                  validator: (value) =>
                      value == null || value.isEmpty ? 'Please select a subject' : null,
                  onChanged: (value) => setState(() {
                    _subjectId = value;
                    _error = null;
                    if (value != reservationOtherSubjectId) {
                      _otherSubject.clear();
                    }
                  }),
                ),
                if (_subjectId == reservationOtherSubjectId) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _otherSubject,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Specify subject *',
                      hintText: 'Enter subject name',
                    ),
                    validator: (value) {
                      if (_subjectId != reservationOtherSubjectId) return null;
                      final text = value?.trim() ?? '';
                      if (text.isEmpty) return 'Please specify the subject.';
                      if (text.length < 3) return 'Enter a short subject name.';
                      if (text.length > 100) return 'Keep it under 100 characters.';
                      return null;
                    },
                  ),
                ],
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final date = OutlinedButton.icon(
                      onPressed: _pickDate,
                      icon: const Icon(AppIcons.calendar, size: 18),
                      label: Text(DateFormat.yMMMd().format(_day)),
                    );
                    final start = OutlinedButton.icon(
                      onPressed: () => _pickTime(isStart: true),
                      icon: const Icon(AppIcons.time, size: 18),
                      label: Text('Start ${_start.format(context)}'),
                    );
                    final end = OutlinedButton.icon(
                      onPressed: () => _pickTime(isStart: false),
                      icon: const Icon(AppIcons.time, size: 18),
                      label: Text('End ${_end.format(context)}'),
                    );
                    if (constraints.maxWidth < 460) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          date,
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(child: start),
                              const SizedBox(width: 8),
                              Expanded(child: end),
                            ],
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: date),
                        const SizedBox(width: 8),
                        Expanded(child: start),
                        const SizedBox(width: 8),
                        Expanded(child: end),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                _AvailabilitySection(
                  slotLabel: _slotLabel(),
                  loading: _availabilityLoading,
                  error: _availabilityError,
                  endAfterStart: _endAfterStart,
                  items: _availabilityItems,
                  selectedLabId: _labId,
                  onRetry: _listenAvailability,
                  onSelect: (item) {
                    if (item.status == LabAvailabilityStatus.reserved ||
                        item.status == LabAvailabilityStatus.unavailable) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('This laboratory is not available at the selected time')),
                      );
                      return;
                    }
                    setState(() => _labId = item.lab.id);
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _purpose,
                  maxLines: 2,
                  maxLength: 500,
                  decoration: const InputDecoration(
                    labelText: 'Purpose of reservation *',
                    hintText: 'e.g. Chemistry lab activity',
                  ),
                  validator: (value) {
                    final text = value?.trim() ?? '';
                    if (text.isEmpty) return 'Enter the purpose of the reservation.';
                    if (text.length > 500) return 'Keep the purpose under 500 characters.';
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _remarks,
                  maxLines: 2,
                  maxLength: 500,
                  decoration: const InputDecoration(
                    labelText: 'Additional remarks (optional)',
                    hintText: 'Any setup notes or special requests',
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                const SizedBox(height: 4),
                InfoBanner(
                  text: widget.actor.isInstructor
                      ? 'Your request will be pending until an administrator approves or declines it.'
                      : 'Your ${widget.actor.role.label.toLowerCase()} account '
                          'creates this booking as approved.',
                  icon: AppIcons.info,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _selectedLabBlocked ? null : _submit,
          child: Text(widget.actor.isInstructor ? 'Request booking' : 'Book'),
        ),
      ],
    );
  }
}
