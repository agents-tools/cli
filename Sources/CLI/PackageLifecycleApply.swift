import ArgumentParser
import Dispatch
import KagomeCore
import KagomeUpdates

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

func completedLifecycleSubmission<Value>(_ submission: LifecycleSubmission<Value>) throws -> Value {
  switch submission {
  case .alreadyRunning:
    throw CoreError.invalidState("The reviewed lifecycle operation is already running.")
  case .completed(let value):
    return value
  }
}

func withLifecycleCancellation<Value: Sendable>(
  _ operation: @escaping @Sendable () async -> Value
) async -> (value: Value, interrupted: Bool) {
  let interrupt = DispatchSource.makeSignalSource(signal: SIGINT)
  let terminate = DispatchSource.makeSignalSource(signal: SIGTERM)
  let previousInterrupt = signal(SIGINT, SIG_IGN)
  let previousTerminate = signal(SIGTERM, SIG_IGN)
  let task = Task {
    let value = await operation()
    return (value, Task.isCancelled)
  }
  for source in [interrupt, terminate] {
    source.setEventHandler { task.cancel() }
    source.resume()
  }
  defer {
    interrupt.cancel()
    terminate.cancel()
    _ = signal(SIGINT, previousInterrupt)
    _ = signal(SIGTERM, previousTerminate)
  }
  return await withTaskCancellationHandler {
    await task.value
  } onCancel: {
    task.cancel()
  }
}

func previewAfterRecovery<Review>(
  scope: InstallScope, recoveryIntent: ExecutionIntent = .restore(), _ preview: () throws -> Review
) throws -> Review {
  do {
    return try preview()
  } catch CoreError.recoveryPending {
    // A read-only review cannot repair a journal. Admit the scope's writer without applying
    // an update, then prepare a fresh review before any lifecycle action can start.
    do {
      try UpdateOperations.withPreparedUpdate(recoveryIntent, scope: scope) { _ in }
    } catch CoreError.transactionRecovered(let path) {
      Terminal.notice(
        "Recovered interrupted transaction at \(HumanPaths().path(path)); retrying once.")
    }
    return try preview()
  }
}

func applyLifecycle<Report, Value>(
  _ review: LifecyclePackageReview<Report, Value>,
  scope: InstallScope, bindingProvider: (any RuntimeBindingProvider)? = nil, json: Bool = false,
  completed: (Value, PackageLifecycleReport?) async throws -> Void = { _, _ in }
) async throws {
  let paths = HumanPaths(scope: scope)
  let preview = LifecycleInspectionReport(scope: scope, inspection: review.lifecycle)
  if !review.lifecycle.actions.isEmpty || !review.lifecycle.diagnostics.isEmpty {
    if json {
      LifecycleOutput.inspection(preview, paths: paths, write: Terminal.notice, showEmpty: false)
    } else {
      LifecycleOutput.inspection(preview, paths: paths, showEmpty: false)
    }
  }
  let (submission, interrupted) = await withLifecycleCancellation {
    await UpdateOperations.perform(review, bindingProvider: bindingProvider)
  }
  let result = try completedLifecycleSubmission(submission)
  let report = PackageLifecycleReport(
    result, diagnostics: review.lifecycle.diagnostics, interrupted: interrupted)
  if let report {
    let actions = report.pre + report.post
    if json {
      if case .failure = result.package.result {
        LifecycleOutput.results(actions, paths: paths, write: Terminal.notice)
      }
    } else {
      LifecycleOutput.results(actions, paths: paths)
    }
  }

  switch result.package.result {
  case .success(let value):
    if result.package.disposition == .rolledBack {
      throw CoreError.invalidState("The package operation rolled back.")
    }
    if result.package.recovery.pending || result.package.disposition == .recoveryRequired {
      if result.package.disposition == .committed { try await completed(value, report) }
      reportPackageDisposition(result.package)
      throw CoreError.recoveryPending(result.package.recovery.diagnostic ?? "Recovery is pending")
    }
    try await completed(value, report)
    if interrupted {
      Terminal.notice(
        "Interrupted after package application (\(result.package.disposition.rawValue)).")
      throw ExitCode.failure
    }
  case .failure(let error):
    reportPackageDisposition(result.package, error: error)
    throw error
  }
}

private func reportPackageDisposition(
  _ completion: UpdateCompletion<some Sendable>, error: (any Error)? = nil
) {
  switch completion.disposition {
  case .committed:
    if !(error is UpdateApplyError) {
      Terminal.notice("Package changes committed before the operation finished.")
    }
  case .rolledBack:
    Terminal.notice("Package changes were rolled back.")
  case .recoveryRequired, .unchanged:
    break
  }
  if completion.recovery.pending, let diagnostic = completion.recovery.diagnostic {
    Terminal.notice(diagnostic)
  }
  if completion.recoveredBeforePreparation {
    Terminal.notice(
      "Recovery finished before application. Review the package again before retrying.")
  }
}
