# Linux verification — Origin 0.4.0 reconciliation (4 Dec 2026)

Environment: Linux container (6.18.44-fc-v1252), Swift version 6.0.3 (swift-6.0.3-RELEASE).
HCG Server: `hcg-agent`, Device Link test device and fixture built from HCG Server commit `6a77e1c` (branch `claude/add-device-origin-role`, on `e2775d6`); packages from `dist/packages` of that commit (5 packages, SHA256SUMS).
Identities: local development service and HCG Server local-development pairing. **Not HCG.** Both agents ran on this one host over loopback.

Command:

```
HCG_SERVER_AGENT_BIN=… HCG_SERVER_PACKAGES_DIR=… HCG_DEVICELINK_TESTDEVICE_BIN=… HCG_SERVER_FIXTURE_BIN=… swift test
```

Result: Executed 53 tests, with 0 failures (0 unexpected) in 11.143 (11.143) seconds

## Test cases

```
ContractTests.testCapabilitiesStatesErrorsAndEvents (0.002 s)
ContractTests.testEngineEmitsOnlyContractEventTypes (0.104 s)
ContractTests.testSigningFormatsAndTiming (0.102 s)
ContractTests.testTransportHeadersPathsAndBodies (0.001 s)
ContractTests.testVersions (0.0 s)
EnrollmentFlowTests.testAdmissionFreshnessFailsClosed (0.13 s)
EnrollmentFlowTests.testCentralOutageKeepsRequestPendingAndRecovers (0.094 s)
EnrollmentFlowTests.testCentralVerifiesDeviceSignatureIndependently (0.076 s)
EnrollmentFlowTests.testDisconnectAndReconnect (0.117 s)
EnrollmentFlowTests.testDuplicateEnrollment (0.108 s)
EnrollmentFlowTests.testExecutionIsNeverGranted (0.178 s)
EnrollmentFlowTests.testExpiredInvitationIsRefused (0.043 s)
EnrollmentFlowTests.testFullFlowApproveConnectRevoke (0.184 s)
EnrollmentFlowTests.testLocalBlockIsEnforcedAndReported (0.097 s)
EnrollmentFlowTests.testLocalNetworkRequiresEncryption (0.046 s)
EnrollmentFlowTests.testMoveToFreePortAndSelfTest (0.031 s)
EnrollmentFlowTests.testPortConflictIsIdentifiedRetriedAndRecovered (0.035 s)
EnrollmentFlowTests.testProductionIsUnavailableWithoutIssuedConfiguration (0.004 s)
EnrollmentFlowTests.testRejectedRequest (0.078 s)
EnrollmentFlowTests.testRemoteRequestsRefusedWhenLocalNetworkIsOff (0.024 s)
EnrollmentFlowTests.testReplayAndInvitationReuseAreRefused (0.154 s)
EnrollmentFlowTests.testSecondCopyCannotRunTheSameGateway (0.029 s)
EnrollmentFlowTests.testWrongSecretCancelsInvitationAfterFiveAttempts (0.074 s)
HCGServerIntegrationTests.testOwnerReviewApproveInventoryRevokeAgainstRealHCGServer (6.488 s)
OrganisationChoiceTests.testCheckSendsRealOrganisationAndZeroUUIDIsRefusedForOrdinaryCallers (0.019 s)
OrganisationChoiceTests.testProductionNeedsOnlyHCGConnectClientAndEcosystemAPI (0.016 s)
OrganisationChoiceTests.testResolutionRules (0.0 s)
OrganisationChoiceTests.testRetiredCentralStatusComesFromEcosystemMe (0.014 s)
PermissionTests.testCentralGrantRevocationIsEnforced (0.035 s)
PermissionTests.testExecutionIsNeverAllowedWhateverCentralSays (0.023 s)
PermissionTests.testFeatureCatalogueMatchesContract (0.0 s)
PermissionTests.testOutageFailsClosedButNeverBlocksRemovingAccess (0.035 s)
PermissionTests.testSignedOutRefusesAndAttributionIsLocal (0.004 s)
ProtocolTests.testCheckCodeIsStableSixDigits (0.002 s)
ProtocolTests.testExecutionIsNeverForwarded (0.001 s)
ProtocolTests.testFingerprintIsSHA256OfSPKI (0.001 s)
ProtocolTests.testInvitationRejectsWrongPrefixCorruptionAndExpiry (0.002 s)
ProtocolTests.testInvitationRoundTripAndWhitespaceTolerance (0.001 s)
ProtocolTests.testInvitationTransportRules (0.104 s)
ProtocolTests.testReplayGuard (0.0 s)
ProtocolTests.testRequestSignatureCoversMethodPathAndBody (0.003 s)
ProtocolTests.testResponseIsBoundToRequestNonceAndPinnedKey (0.004 s)
ProtocolTests.testSecretIsStoredOnlyAsHashAndProofBindsRequest (0.002 s)
ProtocolTests.testSelfSignedCertificateIsValidAndCarriesThePinnedKey (0.003 s)
RetiredGatewayTests.testFreshRetiredOriginCreatesNoGatewayKey (0.004 s)
RetiredGatewayTests.testLocalOwnerAuthorityAndSignInRule (0.011 s)
RetiredGatewayTests.testRetiredGatewayDoesNotListenAndKeepsLegacyRecordsKeysAndSettings (0.108 s)
SecondDeviceEnrollmentTests.testRealSecondComputerAndAppEnrollThroughHCGServer (2.493 s)
SessionTests.testLegacyBareTokenStillLoads (0.0 s)
SessionTests.testOutageDuringRenewalKeepsTheCurrentToken (0.021 s)
SessionTests.testProductionTokenEndpointMustBeHTTPS (0.0 s)
SessionTests.testRefusedRenewalEndsTheSessionCleanly (0.019 s)
SessionTests.testRenewalRotatesAndStoresTheSessionAtomically (0.02 s)
```
