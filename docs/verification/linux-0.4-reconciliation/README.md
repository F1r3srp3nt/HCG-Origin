# Linux verification — Origin 0.4.0 reconciliation (4 Dec 2026)

Environment: Linux container (6.18.44-fc-v1252), Swift version 6.0.3 (swift-6.0.3-RELEASE).
HCG Server: `hcg-agent`, Device Link test device and fixture built from HCG Server commit `6a77e1c` (branch `claude/add-device-origin-role`, on `e2775d6`); packages from `dist/packages` of that commit (5 packages, SHA256SUMS).
Identities: local development service and HCG Server local-development pairing. **Not HCG.** Both agents ran on this one host over loopback.

Command:

```
HCG_SERVER_AGENT_BIN=… HCG_SERVER_PACKAGES_DIR=… HCG_DEVICELINK_TESTDEVICE_BIN=… HCG_SERVER_FIXTURE_BIN=… swift test
```

Result: Executed 52 tests, with 0 failures (0 unexpected) in 18.091 (18.091) seconds

## Test cases

```
ContractTests.testCapabilitiesStatesErrorsAndEvents (0.001 s)
ContractTests.testEngineEmitsOnlyContractEventTypes (0.001 s)
ContractTests.testSigningFormatsAndTiming (0.0 s)
ContractTests.testTransportHeadersPathsAndBodies (0.0 s)
ContractTests.testVersions (0.0 s)
EnrollmentFlowTests.testAdmissionFreshnessFailsClosed (0.12 s)
EnrollmentFlowTests.testCentralOutageKeepsRequestPendingAndRecovers (0.09 s)
EnrollmentFlowTests.testCentralVerifiesDeviceSignatureIndependently (0.065 s)
EnrollmentFlowTests.testDisconnectAndReconnect (0.12 s)
EnrollmentFlowTests.testDuplicateEnrollment (0.095 s)
EnrollmentFlowTests.testExecutionIsNeverGranted (0.084 s)
EnrollmentFlowTests.testExpiredInvitationIsRefused (0.049 s)
EnrollmentFlowTests.testFullFlowApproveConnectRevoke (0.158 s)
EnrollmentFlowTests.testLocalBlockIsEnforcedAndReported (0.095 s)
EnrollmentFlowTests.testLocalNetworkRequiresEncryption (0.034 s)
EnrollmentFlowTests.testMoveToFreePortAndSelfTest (0.026 s)
EnrollmentFlowTests.testPortConflictIsIdentifiedRetriedAndRecovered (8.034 s)
EnrollmentFlowTests.testProductionIsUnavailableWithoutIssuedConfiguration (0.004 s)
EnrollmentFlowTests.testRejectedRequest (0.076 s)
EnrollmentFlowTests.testRemoteRequestsRefusedWhenLocalNetworkIsOff (0.023 s)
EnrollmentFlowTests.testReplayAndInvitationReuseAreRefused (0.042 s)
EnrollmentFlowTests.testSecondCopyCannotRunTheSameGateway (0.02 s)
EnrollmentFlowTests.testWrongSecretCancelsInvitationAfterFiveAttempts (0.052 s)
HCGServerIntegrationTests.testOwnerReviewApproveInventoryRevokeAgainstRealHCGServer (6.257 s)
OrganisationChoiceTests.testCheckSendsRealOrganisationAndZeroUUIDIsRefusedForOrdinaryCallers (0.01 s)
OrganisationChoiceTests.testProductionNeedsOnlyHCGConnectClientAndEcosystemAPI (0.008 s)
OrganisationChoiceTests.testResolutionRules (0.0 s)
PermissionTests.testCentralGrantRevocationIsEnforced (0.024 s)
PermissionTests.testExecutionIsNeverAllowedWhateverCentralSays (0.018 s)
PermissionTests.testFeatureCatalogueMatchesContract (0.0 s)
PermissionTests.testOutageFailsClosedButNeverBlocksRemovingAccess (0.022 s)
PermissionTests.testSignedOutRefusesAndAttributionIsLocal (0.004 s)
ProtocolTests.testCheckCodeIsStableSixDigits (0.001 s)
ProtocolTests.testExecutionIsNeverForwarded (0.0 s)
ProtocolTests.testFingerprintIsSHA256OfSPKI (0.0 s)
ProtocolTests.testInvitationRejectsWrongPrefixCorruptionAndExpiry (0.002 s)
ProtocolTests.testInvitationRoundTripAndWhitespaceTolerance (0.001 s)
ProtocolTests.testInvitationTransportRules (0.003 s)
ProtocolTests.testReplayGuard (0.0 s)
ProtocolTests.testRequestSignatureCoversMethodPathAndBody (0.001 s)
ProtocolTests.testResponseIsBoundToRequestNonceAndPinnedKey (0.002 s)
ProtocolTests.testSecretIsStoredOnlyAsHashAndProofBindsRequest (0.001 s)
ProtocolTests.testSelfSignedCertificateIsValidAndCarriesThePinnedKey (0.001 s)
RetiredGatewayTests.testFreshRetiredOriginCreatesNoGatewayKey (0.003 s)
RetiredGatewayTests.testLocalOwnerAuthorityAndSignInRule (0.007 s)
RetiredGatewayTests.testRetiredGatewayDoesNotListenAndKeepsLegacyRecordsKeysAndSettings (0.082 s)
SecondDeviceEnrollmentTests.testRealSecondComputerAndAppEnrollThroughHCGServer (2.386 s)
SessionTests.testLegacyBareTokenStillLoads (0.0 s)
SessionTests.testOutageDuringRenewalKeepsTheCurrentToken (0.02 s)
SessionTests.testProductionTokenEndpointMustBeHTTPS (0.0 s)
SessionTests.testRefusedRenewalEndsTheSessionCleanly (0.025 s)
SessionTests.testRenewalRotatesAndStoresTheSessionAtomically (0.021 s)
```
