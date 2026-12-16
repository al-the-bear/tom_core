/// The framework's own in-memory doubles, named from the package so a suite
/// takes its doubles from one import. Each is the framework's class, not a
/// copy: kernel and server export them, and this library re-exports them.
library;

export 'package:tom_core_kernel/tom_core_kernel.dart'
    show
        TomInMemoryLogReplayStore,
        TomMemoryClockSettingStore,
        TomMemoryFileTransferClient,
        TomMemoryJobStore,
        TomMemoryLeaseLock,
        TomMemoryLocalStoreEngine,
        TomMemoryResourceSource,
        TomMemorySyncServer;
export 'package:tom_core_server/tom_core_server.dart'
    show
        Tom2FAMemoryAttemptStore,
        Tom2FAMemorySendLimiter,
        TomInMemorySpanExporter,
        TomMemory2FAEnrolmentStore,
        TomMemory2FAGraceStore,
        TomMemoryApiKeyStore,
        TomMemoryAuditAnchorStore,
        TomMemoryAuditQuestionStore,
        TomMemoryAuditSink,
        TomMemoryAuditTrailSource,
        TomMemoryBlobLedger,
        TomMemoryBlobStore,
        TomMemoryBlobStoreBackend,
        TomMemoryDataKeyStore,
        TomMemoryDbMigrator,
        TomMemoryDecisionLog,
        TomMemoryDeliveryReportStore,
        TomMemoryExportRegister,
        TomMemoryExportStore,
        TomMemoryExternalIdentityStore,
        TomMemoryIdempotencyStore,
        TomMemoryInbox,
        TomMemoryInvalidationLog,
        TomMemoryMessageTransport,
        TomMemoryOAuthTokenStore,
        TomMemoryPasskeyChallengeStore,
        TomMemoryRateLimiter,
        TomMemorySagaStore,
        TomMemoryScimStore,
        TomMemorySubjectKeyStore,
        TomMemorySuppressionList,
        TomMemoryTenantRegistry,
        TomMemoryTotpStepStore,
        TomOAuthMemoryStateStore,
        TomWebAuthnSoftwareAuthenticator;
