import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:ethnocount/core/errors/failures.dart';
import 'package:ethnocount/domain/entities/transfer.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/domain/usecases/transfer/create_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/confirm_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/issue_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/issue_partial_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/dispatch_to_courier.dart';
import 'package:ethnocount/domain/usecases/transfer/replace_pending_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/update_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/watch_transfers.dart';

// ─── Events ───

abstract class TransferEvent extends Equatable {
  const TransferEvent();
  @override
  List<Object?> get props => [];
}

class TransfersLoadRequested extends TransferEvent {
  final String? branchId;
  final TransferStatus? statusFilter;
  final DateTime? startDate;
  final DateTime? endDate;
  final String? query;
  final bool loadMore;

  const TransfersLoadRequested({
    this.branchId,
    this.statusFilter,
    this.startDate,
    this.endDate,
    this.query,
    this.loadMore = false,
  });

  @override
  List<Object?> get props =>
      [branchId, statusFilter, startDate, endDate, query, loadMore];
}

class TransferCreateRequested extends TransferEvent {
  final String fromBranchId;
  final String toBranchId;
  final String fromAccountId;
  final String? toAccountId;
  final String? toCurrency;
  final double amount;
  final String currency;
  final double exchangeRate;
  final String commissionType;
  final double commissionValue;
  final String commissionCurrency;
  final String commissionMode;
  final String? commissionAccountId;
  final String idempotencyKey;
  final String? description;
  final String? clientId;
  final String? senderName;
  final String? senderPhone;
  final String? senderInfo;
  final String? receiverName;
  final String? receiverPhone;
  final String? receiverInfo;
  /// Dealer mode (опц.). Если указаны — RPC посчитает spread_profit.
  final double? buyRate;
  final double? sellRate;
  final String? baseCurrency;

  const TransferCreateRequested({
    required this.fromBranchId,
    required this.toBranchId,
    required this.fromAccountId,
    this.toAccountId,
    this.toCurrency,
    required this.amount,
    required this.currency,
    required this.exchangeRate,
    this.commissionType = 'fixed',
    this.commissionValue = 0,
    required this.commissionCurrency,
    this.commissionMode = 'fromSender',
    this.commissionAccountId,
    required this.idempotencyKey,
    this.description,
    this.clientId,
    this.senderName,
    this.senderPhone,
    this.senderInfo,
    this.receiverName,
    this.receiverPhone,
    this.receiverInfo,
    this.buyRate,
    this.sellRate,
    this.baseCurrency,
  });

  @override
  List<Object?> get props => [fromBranchId, toBranchId, amount, idempotencyKey];
}

class TransferConfirmRequested extends TransferEvent {
  final String transferId;
  final String? toAccountId;
  final List<MapEntry<String, double>>? toAccountSplits;
  const TransferConfirmRequested(this.transferId, {this.toAccountId, this.toAccountSplits});
  @override
  List<Object?> get props => [transferId, toAccountId, toAccountSplits];
}

class TransferIssueRequested extends TransferEvent {
  final String transferId;
  const TransferIssueRequested(this.transferId);
  @override
  List<Object?> get props => [transferId];
}

/// Pay out one tranche of a confirmed transfer.
/// `amount` is in receiver currency; `note` is optional bookkeeping comment.
/// [fromAccountId] — счёт получающего филиала, с которого выданы деньги.
class TransferIssuePartialRequested extends TransferEvent {
  final String transferId;
  final double amount;
  final String? note;
  final String? fromAccountId;
  const TransferIssuePartialRequested({
    required this.transferId,
    required this.amount,
    this.note,
    this.fromAccountId,
  });
  @override
  List<Object?> get props => [transferId, amount, note, fromAccountId];
}

class TransferDispatchRequested extends TransferEvent {
  final String transferId;
  final String? courierName;
  final String? courierPhone;
  const TransferDispatchRequested(
    this.transferId, {
    this.courierName,
    this.courierPhone,
  });
  @override
  List<Object?> get props => [transferId, courierName, courierPhone];
}

/// Полное редактирование pending перевода: валюта, сумма, курс,
/// комиссия, счёт-источник + контактные поля.
class TransferReplacePendingRequested extends TransferEvent {
  final String transferId;
  final String? fromAccountId;
  final double? amount;
  final String? currency;
  final String? toCurrency;
  final double? exchangeRate;
  final String? commissionType;
  final double? commissionValue;
  final String? commissionCurrency;
  final String? commissionMode;
  final String? toAccountId;
  final String? description;
  final String? clientId;
  final String? senderName;
  final String? senderPhone;
  final String? senderInfo;
  final String? receiverName;
  final String? receiverPhone;
  final String? receiverInfo;
  final String? amendmentNote;
  final String? commissionAccountId;
  final double? buyRate;
  final double? sellRate;
  final String? baseCurrency;

  const TransferReplacePendingRequested({
    required this.transferId,
    this.fromAccountId,
    this.amount,
    this.currency,
    this.toCurrency,
    this.exchangeRate,
    this.commissionType,
    this.commissionValue,
    this.commissionCurrency,
    this.commissionMode,
    this.toAccountId,
    this.description,
    this.clientId,
    this.senderName,
    this.senderPhone,
    this.senderInfo,
    this.receiverName,
    this.receiverPhone,
    this.receiverInfo,
    this.amendmentNote,
    this.commissionAccountId,
    this.buyRate,
    this.sellRate,
    this.baseCurrency,
  });

  @override
  List<Object?> get props => [transferId, amount, currency, exchangeRate];
}

class TransferUpdateRequested extends TransferEvent {
  final String transferId;
  final double? amount;
  final String? description;
  final String? senderName;
  final String? senderPhone;
  final String? senderInfo;
  final String? receiverName;
  final String? receiverPhone;
  final String? receiverInfo;
  final String? toAccountId;
  final String? toCurrency;
  final double? exchangeRate;
  final String? amendmentNote;

  const TransferUpdateRequested({
    required this.transferId,
    this.amount,
    this.description,
    this.senderName,
    this.senderPhone,
    this.senderInfo,
    this.receiverName,
    this.receiverPhone,
    this.receiverInfo,
    this.toAccountId,
    this.toCurrency,
    this.exchangeRate,
    this.amendmentNote,
  });

  @override
  List<Object?> get props => [
        transferId,
        amount,
        description,
        senderInfo,
        receiverInfo,
        toAccountId,
        toCurrency,
        exchangeRate,
        amendmentNote,
      ];
}

// ─── State ───

enum TransferBlocStatus { initial, loading, loaded, creating, success, error }

class TransferBlocState extends Equatable {
  final TransferBlocStatus status;
  final List<Transfer> transfers;
  final bool hasReachedMax;
  final String? errorMessage;
  final String? successMessage;

  /// Команда (экземпляр события), результат которой несёт это состояние
  /// `success`/`error`. `null` — состояние не от команды (список, realtime,
  /// `loading`). По нему [TransferBlocCommands.runCommand] узнаёт ответ
  /// именно на своё событие. Как и сообщения, не переносится `copyWith`.
  final TransferEvent? completedCommand;

  const TransferBlocState({
    this.status = TransferBlocStatus.initial,
    this.transfers = const [],
    this.hasReachedMax = false,
    this.errorMessage,
    this.successMessage,
    this.completedCommand,
  });

  TransferBlocState copyWith({
    TransferBlocStatus? status,
    List<Transfer>? transfers,
    bool? hasReachedMax,
    String? errorMessage,
    String? successMessage,
    TransferEvent? completedCommand,
  }) {
    return TransferBlocState(
      status: status ?? this.status,
      transfers: transfers ?? this.transfers,
      hasReachedMax: hasReachedMax ?? this.hasReachedMax,
      errorMessage: errorMessage,
      successMessage: successMessage,
      completedCommand: completedCommand,
    );
  }

  @override
  List<Object?> get props =>
      [status, transfers, hasReachedMax, errorMessage, successMessage, completedCommand];
}

// ─── BLoC ───

class TransferBloc extends Bloc<TransferEvent, TransferBlocState> {
  final CreateTransferUseCase _createTransfer;
  final UpdateTransferUseCase _updateTransfer;
  final ReplacePendingTransferUseCase _replacePending;
  final ConfirmTransferUseCase _confirmTransfer;
  final IssueTransferUseCase _issueTransfer;
  final IssuePartialTransferUseCase _issuePartialTransfer;
  final DispatchToCourierUseCase _dispatchToCourier;
  final WatchTransfersUseCase _watchTransfers;

  TransferBloc({
    required CreateTransferUseCase createTransfer,
    required UpdateTransferUseCase updateTransfer,
    required ReplacePendingTransferUseCase replacePending,
    required ConfirmTransferUseCase confirmTransfer,
    required IssueTransferUseCase issueTransfer,
    required IssuePartialTransferUseCase issuePartialTransfer,
    required DispatchToCourierUseCase dispatchToCourier,
    required WatchTransfersUseCase watchTransfers,
  })  : _createTransfer = createTransfer,
        _updateTransfer = updateTransfer,
        _replacePending = replacePending,
        _confirmTransfer = confirmTransfer,
        _issueTransfer = issueTransfer,
        _issuePartialTransfer = issuePartialTransfer,
        _dispatchToCourier = dispatchToCourier,
        _watchTransfers = watchTransfers,
        super(const TransferBlocState()) {
    // restartable: повторный load (смена фильтра/филиала/повторный вход)
    // отменяет предыдущий emit.forEach по realtime-стриму, иначе подписки
    // на канал transfers копятся и конкурируют (утечка + гонка last-wins).
    on<TransfersLoadRequested>(_onLoad, transformer: restartable());
    // droppable: денежно-мутирующие команды. Повторный тап по кнопке, пока
    // первая операция в полёте, не должен запускать вторую мутацию (двойное
    // списание/выдача). Второй идентичный command дропается до завершения.
    on<TransferCreateRequested>(_onCreate, transformer: droppable());
    on<TransferUpdateRequested>(_onUpdate, transformer: droppable());
    on<TransferReplacePendingRequested>(_onReplacePending, transformer: droppable());
    on<TransferConfirmRequested>(_onConfirm, transformer: droppable());
    on<TransferIssueRequested>(_onIssue, transformer: droppable());
    on<TransferIssuePartialRequested>(_onIssuePartial, transformer: droppable());
    on<TransferDispatchRequested>(_onDispatch, transformer: droppable());
  }

  Future<void> _onLoad(
    TransfersLoadRequested event,
    Emitter<TransferBlocState> emit,
  ) async {
    if (state.hasReachedMax && event.loadMore) return;

    if (!event.loadMore) {
      emit(state.copyWith(status: TransferBlocStatus.loading, transfers: [], hasReachedMax: false));
    }

    final currentLimit = event.loadMore ? state.transfers.length + 50 : 50;

    await emit.forEach(
      _watchTransfers(
        branchId: event.branchId,
        statusFilter: event.statusFilter,
        startDate: event.startDate,
        endDate: event.endDate,
        query: event.query,
        limit: currentLimit,
      ),
      onData: (transfers) => state.copyWith(
        status: TransferBlocStatus.loaded,
        transfers: transfers,
        hasReachedMax: transfers.length < currentLimit,
      ),
      onError: (error, _) => state.copyWith(
        status: TransferBlocStatus.error,
        errorMessage: error.toString(),
      ),
    );
  }

  Future<void> _onCreate(
    TransferCreateRequested event,
    Emitter<TransferBlocState> emit,
  ) async {
    emit(state.copyWith(status: TransferBlocStatus.creating));

    final result = await _createTransfer(
      fromBranchId: event.fromBranchId,
      toBranchId: event.toBranchId,
      fromAccountId: event.fromAccountId,
      toAccountId: event.toAccountId,
      toCurrency: event.toCurrency,
      amount: event.amount,
      currency: event.currency,
      exchangeRate: event.exchangeRate,
      commissionType: event.commissionType,
      commissionValue: event.commissionValue,
      commissionCurrency: event.commissionCurrency,
      commissionMode: event.commissionMode,
      commissionAccountId: event.commissionAccountId,
      idempotencyKey: event.idempotencyKey,
      description: event.description,
      clientId: event.clientId,
      senderName: event.senderName,
      senderPhone: event.senderPhone,
      senderInfo: event.senderInfo,
      receiverName: event.receiverName,
      receiverPhone: event.receiverPhone,
      receiverInfo: event.receiverInfo,
      buyRate: event.buyRate,
      sellRate: event.sellRate,
      baseCurrency: event.baseCurrency,
    );

    result.fold(
      (failure) => emit(state.copyWith(
        status: TransferBlocStatus.error,
        completedCommand: event,
        errorMessage: failure.message,
      )),
      (transfer) => emit(state.copyWith(
        status: TransferBlocStatus.success,
        completedCommand: event,
        successMessage: 'Transfer created — pending confirmation',
      )),
    );
  }

  Future<void> _onUpdate(
    TransferUpdateRequested event,
    Emitter<TransferBlocState> emit,
  ) async {
    emit(state.copyWith(status: TransferBlocStatus.loading));

    final result = await _updateTransfer(
      transferId: event.transferId,
      amount: event.amount,
      description: event.description,
      senderName: event.senderName,
      senderPhone: event.senderPhone,
      senderInfo: event.senderInfo,
      receiverName: event.receiverName,
      receiverPhone: event.receiverPhone,
      receiverInfo: event.receiverInfo,
      toAccountId: event.toAccountId,
      toCurrency: event.toCurrency,
      exchangeRate: event.exchangeRate,
      amendmentNote: event.amendmentNote,
    );
    result.fold(
      (failure) => emit(state.copyWith(
        status: TransferBlocStatus.error,
        completedCommand: event,
        errorMessage: failure.message,
      )),
      (_) => emit(state.copyWith(
        status: TransferBlocStatus.success,
        completedCommand: event,
        successMessage: 'Перевод обновлён',
      )),
    );
  }

  Future<void> _onConfirm(
    TransferConfirmRequested event,
    Emitter<TransferBlocState> emit,
  ) async {
    emit(state.copyWith(status: TransferBlocStatus.loading));

    final result = await _confirmTransfer(
      transferId: event.transferId,
      toAccountId: event.toAccountId,
      toAccountSplits: event.toAccountSplits,
    );
    result.fold(
      (failure) => emit(state.copyWith(
        status: TransferBlocStatus.error,
        completedCommand: event,
        errorMessage: failure.message,
      )),
      (_) => emit(state.copyWith(
        status: TransferBlocStatus.success,
        completedCommand: event,
        successMessage: 'Transfer confirmed',
      )),
    );
  }

  Future<void> _onIssue(
    TransferIssueRequested event,
    Emitter<TransferBlocState> emit,
  ) async {
    emit(state.copyWith(status: TransferBlocStatus.loading));

    final result = await _issueTransfer(transferId: event.transferId);
    result.fold(
      (failure) => emit(state.copyWith(
        status: TransferBlocStatus.error,
        completedCommand: event,
        errorMessage: failure.message,
      )),
      (_) => emit(state.copyWith(
        status: TransferBlocStatus.success,
        completedCommand: event,
        successMessage: 'Перевод отмечен как выдан',
      )),
    );
  }

  Future<void> _onIssuePartial(
    TransferIssuePartialRequested event,
    Emitter<TransferBlocState> emit,
  ) async {
    emit(state.copyWith(status: TransferBlocStatus.loading));

    final result = await _issuePartialTransfer(
      transferId: event.transferId,
      amount: event.amount,
      note: event.note,
      fromAccountId: event.fromAccountId,
    );
    result.fold(
      (failure) => emit(state.copyWith(
        status: TransferBlocStatus.error,
        completedCommand: event,
        errorMessage: failure.message,
      )),
      (fullyIssued) => emit(state.copyWith(
        status: TransferBlocStatus.success,
        completedCommand: event,
        successMessage: fullyIssued
            ? 'Перевод полностью выдан'
            : 'Выдано ${event.amount.toStringAsFixed(2)} — перевод остаётся открытым',
      )),
    );
  }

  Future<void> _onReplacePending(
    TransferReplacePendingRequested event,
    Emitter<TransferBlocState> emit,
  ) async {
    emit(state.copyWith(status: TransferBlocStatus.loading));

    final result = await _replacePending(
      transferId: event.transferId,
      fromAccountId: event.fromAccountId,
      amount: event.amount,
      currency: event.currency,
      toCurrency: event.toCurrency,
      exchangeRate: event.exchangeRate,
      commissionType: event.commissionType,
      commissionValue: event.commissionValue,
      commissionCurrency: event.commissionCurrency,
      commissionMode: event.commissionMode,
      toAccountId: event.toAccountId,
      description: event.description,
      clientId: event.clientId,
      senderName: event.senderName,
      senderPhone: event.senderPhone,
      senderInfo: event.senderInfo,
      receiverName: event.receiverName,
      receiverPhone: event.receiverPhone,
      receiverInfo: event.receiverInfo,
      amendmentNote: event.amendmentNote,
      commissionAccountId: event.commissionAccountId,
      buyRate: event.buyRate,
      sellRate: event.sellRate,
      baseCurrency: event.baseCurrency,
    );
    result.fold(
      (failure) => emit(state.copyWith(
        status: TransferBlocStatus.error,
        completedCommand: event,
        errorMessage: failure.message,
      )),
      (_) => emit(state.copyWith(
        status: TransferBlocStatus.success,
        completedCommand: event,
        successMessage: 'Перевод обновлён',
      )),
    );
  }

  Future<void> _onDispatch(
    TransferDispatchRequested event,
    Emitter<TransferBlocState> emit,
  ) async {
    emit(state.copyWith(status: TransferBlocStatus.loading));

    final result = await _dispatchToCourier(
      transferId: event.transferId,
      courierName: event.courierName,
      courierPhone: event.courierPhone,
    );
    result.fold(
      (failure) => emit(state.copyWith(
        status: TransferBlocStatus.error,
        completedCommand: event,
        errorMessage: failure.message,
      )),
      (_) => emit(state.copyWith(
        status: TransferBlocStatus.success,
        completedCommand: event,
        successMessage: 'Перевод передан курьеру',
      )),
    );
  }
}

/// Команда с ожиданием ответа сервера — для форм, которые закрываются
/// только после успеха (`confirmMoneyOp(onConfirm: …)`).
extension TransferBlocCommands on TransferBloc {
  /// Отправляет [event] и ждёт ответа обработчика именно этой команды:
  /// состояния `success`/`error`, у которого
  /// [TransferBlocState.completedCommand] — тот же экземпляр [event]
  /// (сравнение по `identical`, не по `==`). Поэтому
  ///   • `success` другой команды (например, предыдущей выдачи, которая
  ///     ещё шла, когда диалог отвалился по таймауту) эту форму не
  ///     закроет;
  ///   • ошибка realtime-подписки на список (`completedCommand == null`)
  ///     не считается ошибкой операции.
  ///
  /// При ошибке бросает [ServerFailure] с текстом сервера (его показывает
  /// `FormErrorBanner`). Если ответа нет за [timeout] — `TimeoutException`
  /// («операция могла пройти — проверьте журнал»). Так же честно уходит в
  /// таймаут событие, отброшенное `droppable()`, пока такая же команда
  /// ещё выполняется.
  Future<void> runCommand(
    TransferEvent event, {
    Duration timeout = const Duration(seconds: 45),
  }) async {
    final completer = Completer<TransferBlocState>();
    final sub = stream.listen((s) {
      if (!completer.isCompleted && identical(s.completedCommand, event)) {
        completer.complete(s);
      }
    });
    try {
      add(event);
      final s = await completer.future.timeout(timeout);
      if (s.status == TransferBlocStatus.error) {
        final msg = (s.errorMessage ?? '').trim();
        throw ServerFailure(msg.isEmpty ? 'Операция не проведена' : msg);
      }
    } finally {
      await sub.cancel();
    }
  }
}
