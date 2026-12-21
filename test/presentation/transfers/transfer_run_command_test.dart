import 'dart:async';

import 'package:dartz/dartz.dart';
import 'package:ethnocount/core/errors/failures.dart';
import 'package:ethnocount/domain/entities/transfer.dart';
import 'package:ethnocount/domain/repositories/transfer_repository.dart';
import 'package:ethnocount/domain/usecases/transfer/confirm_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/create_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/dispatch_to_courier.dart';
import 'package:ethnocount/domain/usecases/transfer/issue_partial_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/issue_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/replace_pending_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/update_transfer.dart';
import 'package:ethnocount/domain/usecases/transfer/watch_transfers.dart';
import 'package:ethnocount/presentation/transfers/bloc/transfer_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockTransferRepository extends Mock implements TransferRepository {}

TransferBloc _bloc(TransferRepository repo) => TransferBloc(
      createTransfer: CreateTransferUseCase(repo),
      updateTransfer: UpdateTransferUseCase(repo),
      replacePending: ReplacePendingTransferUseCase(repo),
      confirmTransfer: ConfirmTransferUseCase(repo),
      issueTransfer: IssueTransferUseCase(repo),
      issuePartialTransfer: IssuePartialTransferUseCase(repo),
      dispatchToCourier: DispatchToCourierUseCase(repo),
      watchTransfers: WatchTransfersUseCase(repo),
    );

void main() {
  late _MockTransferRepository repo;
  late TransferBloc bloc;

  setUp(() {
    repo = _MockTransferRepository();
    bloc = _bloc(repo);
  });

  tearDown(() => bloc.close());

  test('успех своей команды завершает runCommand', () async {
    when(() => repo.issueTransfer(transferId: 'A'))
        .thenAnswer((_) async => const Right(null));

    await bloc.runCommand(const TransferIssueRequested('A'));

    expect(bloc.state.status, TransferBlocStatus.success);
  });

  test('ошибка своей команды — ServerFailure с текстом сервера', () async {
    when(() => repo.issueTransfer(transferId: 'A')).thenAnswer(
        (_) async => const Left(ServerFailure('Недостаточно средств')));

    await expectLater(
      bloc.runCommand(TransferIssueRequested('A')),
      throwsA(isA<ServerFailure>()
          .having((f) => f.message, 'message', 'Недостаточно средств')),
    );
  });

  test(
      'команда, отброшенная droppable, не закрывается чужим success '
      '(уходит в таймаут)', () async {
    final slowA = Completer<Either<Failure, void>>();
    when(() => repo.issueTransfer(transferId: 'A'))
        .thenAnswer((_) => slowA.future);
    when(() => repo.issueTransfer(transferId: 'B'))
        .thenAnswer((_) async => const Right(null));

    // Выдача A висит (диалог A уже закрыт по таймауту — результат не ждём).
    final runA = bloc.runCommand(TransferIssueRequested('A'));
    await Future<void>.delayed(Duration.zero);

    // Выдача B отбрасывается droppable, пока A в полёте.
    final runB = bloc.runCommand(
      TransferIssueRequested('B'),
      timeout: const Duration(milliseconds: 300),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // A завершилась успехом — форма B не должна считать это своим успехом.
    slowA.complete(const Right(null));
    await runA;

    await expectLater(runB, throwsA(isA<TimeoutException>()));
    verifyNever(() => repo.issueTransfer(transferId: 'B'));
  });

  test('ошибка realtime-списка во время команды — не ошибка операции',
      () async {
    final list = StreamController<List<Transfer>>();
    addTearDown(list.close);
    when(() => repo.watchTransfers(
          branchId: any(named: 'branchId'),
          statusFilter: any(named: 'statusFilter'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
          query: any(named: 'query'),
          limit: any(named: 'limit'),
          startAfter: any(named: 'startAfter'),
        )).thenAnswer((_) => list.stream);

    final confirm = Completer<Either<Failure, void>>();
    when(() => repo.confirmTransfer(
          transferId: 'A',
          toAccountId: any(named: 'toAccountId'),
          toAccountSplits: any(named: 'toAccountSplits'),
        )).thenAnswer((_) => confirm.future);

    bloc.add(const TransfersLoadRequested());
    await Future<void>.delayed(Duration.zero);

    final run = bloc.runCommand(TransferConfirmRequested('A'));
    await Future<void>.delayed(Duration.zero);

    list.addError(Exception('realtime: соединение потеряно'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(bloc.state.status, TransferBlocStatus.error);

    confirm.complete(const Right(null));
    await expectLater(run, completes);
  });
}
