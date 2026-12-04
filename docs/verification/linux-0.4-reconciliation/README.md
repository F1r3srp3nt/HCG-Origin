# Linux verification — Origin 0.4.0 reconciliation (4 Dec 2026)

Environment: Linux container (6.18.44-fc-v1252), Swift version 6.0.3 (swift-6.0.3-RELEASE).
HCG Server: `hcg-agent`, Device Link test device and fixture built from HCG Server commit `6a77e1c` (branch `claude/add-device-origin-role`, on `e2775d6`); packages from `dist/packages` of that commit (5 packages, SHA256SUMS).
Identities: local development service and HCG Server local-development pairing. **Not HCG.** Both agents ran on this one host over loopback.

Command:

```
HCG_SERVER_AGENT_BIN=… HCG_SERVER_PACKAGES_DIR=… HCG_DEVICELINK_TESTDEVICE_BIN=… HCG_SERVER_FIXTURE_BIN=… swift test
```

Result: Executed 52 tests, with 0 failures (0 unexpected) in 10.378 (10.378) seconds

## Test cases

```
ContractTests.testCapabilitiesStatesErrorsAndEvents (0.101 s)
ContractTests.testEngineEmitsOnlyContractEventTypes (0.004 s)
ContractTests.testSigningFormatsAndTiming (0.001 s)
ContractTests.testTransportHeadersPathsAndBodies (0.101 s)
ContractTests.testVersions (0.0 s)
EnrollmentFlowTests.testAdmissionFreshnessFailsClosed (0.111 s)
EnrollmentFlowTests.testCentralOutageKeepsRequestPendingAndRecovers (0.092 s)
EnrollmentFlowTests.testCentralVerifiesDeviceSignatureIndependently (0.07 s)
EnrollmentFlowTests.testDisconnectAndReconnect (0.1 s)
EnrollmentFlowTests.testDuplicateEnrollment (0.097 s)
EnrollmentFlowTests.testExecutionIsNeverGranted (0.07 s)
EnrollmentFlowTests.testExpiredInvitationIsRefused (0.036 s)
EnrollmentFlowTests.testFullFlowApproveConnectRevoke (0.157 s)
EnrollmentFlowTests.testLocalBlockIsEnforcedAndReported (0.191 s)
EnrollmentFlowTests.testLocalNetworkRequiresEncryption (0.038 s)
EnrollmentFlowTests.testMoveToFreePortAndSelfTest (0.026 s)
EnrollmentFlowTests.testPortConflictIsIdentifiedRetriedAndRecovered (0.031 s)
EnrollmentFlowTests.testProductionIsUnavailableWithoutIssuedConfiguration (0.004 s)
EnrollmentFlowTests.testRejectedRequest (0.071 s)
EnrollmentFlowTests.testRemoteRequestsRefusedWhenLocalNetworkIsOff (0.023 s)
EnrollmentFlowTests.testReplayAndInvitationReuseAreRefused (0.039 s)
EnrollmentFlowTests.testSecondCopyCannotRunTheSameGateway (0.019 s)
EnrollmentFlowTests.testWrongSecretCancelsInvitationAfterFiveAttempts (0.054 s)
HCGServerIntegrationTests.testOwnerReviewApproveInventoryRevokeAgainstRealHCGServer (6.289 s)
OrganisationChoiceTests.testCheckSendsRealOrganisationAndZeroUUIDIsRefusedForOrdinaryCallers (0.009 s)
OrganisationChoiceTests.testProductionNeedsOnlyHCGConnectClientAndEcosystemAPI (0.009 s)
OrganisationChoiceTests.testResolutionRules (0.0 s)
PermissionTests.testCentralGrantRevocationIsEnforced (0.033 s)
PermissionTests.testExecutionIsNeverAllowedWhateverCentralSays (0.024 s)
PermissionTests.testFeatureCatalogueMatchesContract (0.0 s)
PermissionTests.testOutageFailsClosedButNeverBlocksRemovingAccess (0.026 s)
PermissionTests.testSignedOutRefusesAndAttributionIsLocal (0.004 s)
ProtocolTests.testCheckCodeIsStableSixDigits (0.001 s)
ProtocolTests.testExecutionIsNeverForwarded (0.0 s)
ProtocolTests.testFingerprintIsSHA256OfSPKI (0.001 s)
ProtocolTests.testInvitationRejectsWrongPrefixCorruptionAndExpiry (0.001 s)
ProtocolTests.testInvitationRoundTripAndWhitespaceTolerance (0.001 s)
ProtocolTests.testInvitationTransportRules (0.002 s)
ProtocolTests.testReplayGuard (0.0 s)
ProtocolTests.testRequestSignatureCoversMethodPathAndBody (0.002 s)
ProtocolTests.testResponseIsBoundToRequestNonceAndPinnedKey (0.003 s)
ProtocolTests.testSecretIsStoredOnlyAsHashAndProofBindsRequest (0.001 s)
ProtocolTests.testSelfSignedCertificateIsValidAndCarriesThePinnedKey (0.002 s)
RetiredGatewayTests.testFreshRetiredOriginCreatesNoGatewayKey (0.004 s)
RetiredGatewayTests.testLocalOwnerAuthorityAndSignInRule (0.009 s)
RetiredGatewayTests.testRetiredGatewayDoesNotListenAndKeepsLegacyRecordsKeysAndSettings (0.185 s)
SecondDeviceEnrollmentTests.testRealSecondComputerAndAppEnrollThroughHCGServer (2.248 s)
SessionTests.testLegacyBareTokenStillLoads (0.0 s)
SessionTests.testOutageDuringRenewalKeepsTheCurrentToken (0.027 s)
SessionTests.testProductionTokenEndpointMustBeHTTPS (0.0 s)
SessionTests.testRefusedRenewalEndsTheSessionCleanly (0.032 s)
SessionTests.testRenewalRotatesAndStoresTheSessionAtomically (0.029 s)
```
