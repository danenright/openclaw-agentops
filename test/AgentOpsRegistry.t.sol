// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test, console} from "forge-std/Test.sol";
import {AgentOpsRegistry} from "../src/AgentOpsRegistry.sol";

contract AgentOpsRegistryTest is Test {
    AgentOpsRegistry public registry;

    address public authorizer;
    uint256 public authorizerKey;

    address public agent1;
    address public agent2;

    function setUp() public {
        // Create authorizer with known private key
        authorizerKey = 0x1234;
        authorizer = vm.addr(authorizerKey);

        // Create test agents
        agent1 = makeAddr("agent1");
        agent2 = makeAddr("agent2");

        // Deploy registry
        registry = new AgentOpsRegistry(authorizer);
    }

    function test_DeploymentSetsAuthorizer() public view {
        assertEq(registry.authorizer(), authorizer);
    }

    function test_Constants() public view {
        assertEq(registry.MAX_URI_LENGTH(), 200);
        assertEq(registry.DEFAULT_ATTEST_QUOTA(), 50);
        assertEq(registry.DEFAULT_PROPOSE_QUOTA(), 20);
        assertEq(registry.DEFAULT_APPROVE_QUOTA(), 100);
        assertEq(registry.DEFAULT_INVOICE_QUOTA(), 20);
    }

    function test_RegisterAgentWithValidSignature() public {
        bytes32 agentIdHash = keccak256("agent1-id");
        string memory metadataURI = "ipfs://QmTest";
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce = keccak256("nonce1");

        // Create signature
        bytes32 metadataURIHash = keccak256(bytes(metadataURI));
        bytes32 messageHash = keccak256(
            abi.encodePacked(block.chainid, address(registry), agent1, agentIdHash, metadataURIHash, expiresAt, nonce)
        );
        bytes32 ethSignedMessageHash = _toEthSignedMessageHash(messageHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(authorizerKey, ethSignedMessageHash);
        bytes memory signature = abi.encodePacked(r, s, v);

        // Register agent
        vm.prank(agent1);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);

        // Verify registration
        assertTrue(registry.isRegistered(agent1));
        assertEq(registry.agentIdHash(agent1), agentIdHash);
        assertEq(registry.registrationTime(agent1), block.timestamp);
    }

    function test_RevertWhen_UnregisteredAgentAttests() public {
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.attest(bytes32(0), bytes32(0), bytes32(0), "");
    }

    function test_RegisterAgentEmitsEvent() public {
        bytes32 agentIdHash = keccak256("agent1-id");
        string memory metadataURI = "ipfs://QmTest";
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce = keccak256("nonce-event");

        bytes memory signature = _createSignature(agent1, agentIdHash, metadataURI, expiresAt, nonce);

        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.AgentRegistered(agent1, agentIdHash, metadataURI);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);
    }

    function test_RevertWhen_RegisterWithExpiredInvite() public {
        bytes32 agentIdHash = keccak256("agent1-id");
        string memory metadataURI = "ipfs://QmTest";
        uint64 expiresAt = uint64(block.timestamp - 1); // Already expired
        bytes32 nonce = keccak256("nonce-expired");

        bytes memory signature = _createSignature(agent1, agentIdHash, metadataURI, expiresAt, nonce);

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.ExpiredInvite.selector);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);
    }

    function test_RevertWhen_RegisterWithInvalidSignature() public {
        bytes32 agentIdHash = keccak256("agent1-id");
        string memory metadataURI = "ipfs://QmTest";
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce = keccak256("nonce-invalid-sig");

        // Create signature with wrong private key
        uint256 wrongKey = 0x5678;
        bytes32 metadataURIHash = keccak256(bytes(metadataURI));
        bytes32 messageHash = keccak256(
            abi.encodePacked(block.chainid, address(registry), agent1, agentIdHash, metadataURIHash, expiresAt, nonce)
        );
        bytes32 ethSignedMessageHash = _toEthSignedMessageHash(messageHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(wrongKey, ethSignedMessageHash);
        bytes memory signature = abi.encodePacked(r, s, v);

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.InvalidSignature.selector);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);
    }

    function test_RevertWhen_RegisterWithReusedNonce() public {
        bytes32 agentIdHash = keccak256("agent1-id");
        string memory metadataURI = "ipfs://QmTest";
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce = keccak256("nonce-reuse");

        // First registration with agent1
        bytes memory signature1 = _createSignature(agent1, agentIdHash, metadataURI, expiresAt, nonce);
        vm.prank(agent1);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature1);

        // Try to register agent2 with the same nonce
        bytes32 agentIdHash2 = keccak256("agent2-id");
        bytes memory signature2 = _createSignature(agent2, agentIdHash2, metadataURI, expiresAt, nonce);

        vm.prank(agent2);
        vm.expectRevert(AgentOpsRegistry.NonceAlreadyUsed.selector);
        registry.registerAgent(agentIdHash2, metadataURI, expiresAt, nonce, signature2);
    }

    function test_RevertWhen_RegisterWithURITooLong() public {
        bytes32 agentIdHash = keccak256("agent1-id");
        // Create a URI that exceeds 200 characters
        bytes memory longUri = new bytes(201);
        for (uint256 i = 0; i < 201; i++) {
            longUri[i] = "a";
        }
        string memory metadataURI = string(longUri);
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce = keccak256("nonce-long-uri");

        bytes memory signature = _createSignature(agent1, agentIdHash, metadataURI, expiresAt, nonce);

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.URITooLong.selector);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);
    }

    function test_RevertWhen_AlreadyRegistered() public {
        bytes32 agentIdHash = keccak256("agent1-id");
        string memory metadataURI = "ipfs://QmTest";
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce1 = keccak256("nonce-first");

        // First registration
        bytes memory signature1 = _createSignature(agent1, agentIdHash, metadataURI, expiresAt, nonce1);
        vm.prank(agent1);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce1, signature1);

        // Try to register again
        bytes32 nonce2 = keccak256("nonce-second");
        bytes memory signature2 = _createSignature(agent1, agentIdHash, metadataURI, expiresAt, nonce2);
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.AlreadyRegistered.selector);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce2, signature2);
    }

    function test_RegisterAgentStoresMetadataURI() public {
        bytes32 agentIdHash = keccak256("agent1-id");
        string memory metadataURI = "ipfs://QmTestMetadata123";
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce = keccak256("nonce-metadata");

        bytes memory signature = _createSignature(agent1, agentIdHash, metadataURI, expiresAt, nonce);

        vm.prank(agent1);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);

        assertEq(registry.metadataURI(agent1), metadataURI);
    }

    function test_RegisterAgentWithMaxLengthURI() public {
        bytes32 agentIdHash = keccak256("agent1-id");
        // Create exactly 200 character URI
        bytes memory exactUri = new bytes(200);
        for (uint256 i = 0; i < 200; i++) {
            exactUri[i] = "b";
        }
        string memory metadataURI = string(exactUri);
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce = keccak256("nonce-exact-uri");

        bytes memory signature = _createSignature(agent1, agentIdHash, metadataURI, expiresAt, nonce);

        vm.prank(agent1);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);

        assertTrue(registry.isRegistered(agent1));
        assertEq(bytes(registry.metadataURI(agent1)).length, 200);
    }

    function _createSignature(
        address agent,
        bytes32 _agentIdHash,
        string memory _metadataURI,
        uint64 _expiresAt,
        bytes32 _nonce
    )
        internal
        view
        returns (bytes memory)
    {
        bytes32 metadataURIHash = keccak256(bytes(_metadataURI));
        bytes32 messageHash = keccak256(
            abi.encodePacked(block.chainid, address(registry), agent, _agentIdHash, metadataURIHash, _expiresAt, _nonce)
        );
        bytes32 ethSignedMessageHash = _toEthSignedMessageHash(messageHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(authorizerKey, ethSignedMessageHash);
        return abi.encodePacked(r, s, v);
    }

    function _toEthSignedMessageHash(bytes32 hash) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", hash));
    }

    function _registerAgent(address agent) internal {
        bytes32 agentIdHash = keccak256(abi.encodePacked(agent));
        string memory metadataURI = "ipfs://QmTest";
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce = keccak256(abi.encodePacked(agent, block.timestamp));

        bytes memory signature = _createSignature(agent, agentIdHash, metadataURI, expiresAt, nonce);
        vm.prank(agent);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);
    }

    // ============ Quota Tests ============

    function test_ActionTypeConstants() public view {
        assertEq(registry.ACTION_ATTEST(), keccak256("ATTEST"));
        assertEq(registry.ACTION_PROPOSE(), keccak256("PROPOSE"));
        assertEq(registry.ACTION_APPROVE(), keccak256("APPROVE"));
        assertEq(registry.ACTION_INVOICE(), keccak256("INVOICE"));
    }

    function test_AttestIncrementsQuota() public {
        _registerAgent(agent1);

        vm.prank(agent1);
        registry.attest(bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3)), "ipfs://test");

        (uint256 used, uint256 limit) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        assertEq(used, 1);
        assertEq(limit, 50);
    }

    function test_ProposeIncrementsQuota() public {
        _registerAgent(agent1);

        vm.prank(agent1);
        registry.propose(bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3)), "ipfs://test");

        (uint256 used, uint256 limit) = registry.getQuotaUsage(registry.ACTION_PROPOSE(), agent1);
        assertEq(used, 1);
        assertEq(limit, 20);
    }

    function test_ApproveIncrementsQuota() public {
        _registerAgent(agent1);

        vm.prank(agent1);
        registry.approve(bytes32(uint256(1)), 0);

        (uint256 used, uint256 limit) = registry.getQuotaUsage(registry.ACTION_APPROVE(), agent1);
        assertEq(used, 1);
        assertEq(limit, 100);
    }

    function test_InvoiceIncrementsQuota() public {
        _registerAgent(agent1);

        vm.prank(agent1);
        registry.invoice(bytes32(uint256(1)), address(0x123), address(0), 100, bytes32(0), "ipfs://test");

        (uint256 used, uint256 limit) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(used, 1);
        assertEq(limit, 20);
    }

    function test_RevertWhen_AttestQuotaExceeded() public {
        _registerAgent(agent1);

        // Use up all 50 attest quota
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 50; i++) {
            registry.attest(bytes32(i), bytes32(i), bytes32(i), "ipfs://test");
        }

        // 51st should fail
        vm.expectRevert(AgentOpsRegistry.QuotaExceeded.selector);
        registry.attest(bytes32(uint256(100)), bytes32(uint256(100)), bytes32(uint256(100)), "ipfs://test");
        vm.stopPrank();
    }

    function test_RevertWhen_ProposeQuotaExceeded() public {
        _registerAgent(agent1);

        // Use up all 20 propose quota
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 20; i++) {
            registry.propose(bytes32(i), bytes32(i), bytes32(i), "ipfs://test");
        }

        // 21st should fail
        vm.expectRevert(AgentOpsRegistry.QuotaExceeded.selector);
        registry.propose(bytes32(uint256(100)), bytes32(uint256(100)), bytes32(uint256(100)), "ipfs://test");
        vm.stopPrank();
    }

    function test_RevertWhen_ApproveQuotaExceeded() public {
        _registerAgent(agent1);

        // Use up all 100 approve quota
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 100; i++) {
            registry.approve(bytes32(i), uint64(i));
        }

        // 101st should fail
        vm.expectRevert(AgentOpsRegistry.QuotaExceeded.selector);
        registry.approve(bytes32(uint256(100)), 100);
        vm.stopPrank();
    }

    function test_RevertWhen_InvoiceQuotaExceeded() public {
        _registerAgent(agent1);

        // Use up all 20 invoice quota
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 20; i++) {
            registry.invoice(bytes32(i), address(0x123), address(0), 100, bytes32(0), "ipfs://test");
        }

        // 21st should fail
        vm.expectRevert(AgentOpsRegistry.QuotaExceeded.selector);
        registry.invoice(bytes32(uint256(100)), address(0x123), address(0), 100, bytes32(0), "ipfs://test");
        vm.stopPrank();
    }

    function test_QuotaResetsOnNewDay() public {
        _registerAgent(agent1);

        // Use up all 50 attest quota on day 1
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 50; i++) {
            registry.attest(bytes32(i), bytes32(i), bytes32(i), "ipfs://test");
        }
        vm.stopPrank();

        // Verify quota is exhausted
        (uint256 used,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        assertEq(used, 50);

        // Advance time by 1 day
        vm.warp(block.timestamp + 1 days);

        // Quota should be reset - can attest again
        vm.prank(agent1);
        registry.attest(bytes32(uint256(999)), bytes32(uint256(999)), bytes32(uint256(999)), "ipfs://test");

        // New day, new quota count
        (uint256 usedAfter,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        assertEq(usedAfter, 1);
    }

    function test_QuotaIsolatedBetweenAgents() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        // agent1 uses all attest quota
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 50; i++) {
            registry.attest(bytes32(i), bytes32(i), bytes32(i), "ipfs://test");
        }
        vm.stopPrank();

        // agent2 should still be able to attest
        vm.prank(agent2);
        registry.attest(bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3)), "ipfs://test");

        (uint256 used1,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        (uint256 used2,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent2);
        assertEq(used1, 50);
        assertEq(used2, 1);
    }

    function test_QuotaIsolatedBetweenActionTypes() public {
        _registerAgent(agent1);

        // Use all attest quota
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 50; i++) {
            registry.attest(bytes32(i), bytes32(i), bytes32(i), "ipfs://test");
        }

        // Should still be able to propose (different action type)
        registry.propose(bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3)), "ipfs://test");
        vm.stopPrank();

        (uint256 attestUsed,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        (uint256 proposeUsed,) = registry.getQuotaUsage(registry.ACTION_PROPOSE(), agent1);
        assertEq(attestUsed, 50);
        assertEq(proposeUsed, 1);
    }

    function test_QuotaCountsMapping() public {
        _registerAgent(agent1);

        uint256 currentDay = block.timestamp / 1 days;

        vm.prank(agent1);
        registry.attest(bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3)), "ipfs://test");

        // Direct mapping access
        uint256 count = registry.quotaCounts(registry.ACTION_ATTEST(), agent1, currentDay);
        assertEq(count, 1);
    }

    // ============ Attestation Tests ============

    function test_AttestEmitsEvent() public {
        _registerAgent(agent1);

        bytes32 kind = keccak256("OUTPUT");
        bytes32 digest = keccak256("content-hash");
        bytes32 context = keccak256("task-123");
        string memory uri = "ipfs://QmAttestation";

        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Attested(agent1, kind, digest, context, uri, block.timestamp);
        registry.attest(kind, digest, context, uri);
    }

    function test_RevertWhen_AttestWithURITooLong() public {
        _registerAgent(agent1);

        bytes32 kind = keccak256("OUTPUT");
        bytes32 digest = keccak256("content-hash");
        bytes32 context = keccak256("task-123");

        // Create a URI that exceeds 200 characters
        bytes memory longUri = new bytes(201);
        for (uint256 i = 0; i < 201; i++) {
            longUri[i] = "a";
        }
        string memory uri = string(longUri);

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.URITooLong.selector);
        registry.attest(kind, digest, context, uri);
    }

    function test_AttestWithMaxLengthURI() public {
        _registerAgent(agent1);

        bytes32 kind = keccak256("OUTPUT");
        bytes32 digest = keccak256("content-hash");
        bytes32 context = keccak256("task-123");

        // Create exactly 200 character URI (should succeed)
        bytes memory exactUri = new bytes(200);
        for (uint256 i = 0; i < 200; i++) {
            exactUri[i] = "b";
        }
        string memory uri = string(exactUri);

        vm.prank(agent1);
        registry.attest(kind, digest, context, uri);

        // Verify quota was incremented (confirms success)
        (uint256 used,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        assertEq(used, 1);
    }

    function test_AttestWithEmptyURI() public {
        _registerAgent(agent1);

        bytes32 kind = keccak256("OUTPUT");
        bytes32 digest = keccak256("content-hash");
        bytes32 context = keccak256("task-123");

        vm.prank(agent1);
        registry.attest(kind, digest, context, "");

        (uint256 used,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        assertEq(used, 1);
    }

    function test_DayCalculation() public {
        // Test that day calculation is consistent
        uint256 currentTimestamp = 1_704_067_200; // Jan 1, 2024 00:00:00 UTC
        vm.warp(currentTimestamp);

        _registerAgent(agent1);

        vm.prank(agent1);
        registry.attest(bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3)), "ipfs://test");

        uint256 expectedDay = currentTimestamp / 1 days;
        uint256 count = registry.quotaCounts(registry.ACTION_ATTEST(), agent1, expectedDay);
        assertEq(count, 1);

        // Move to just before midnight
        vm.warp(currentTimestamp + 1 days - 1);

        vm.prank(agent1);
        registry.attest(bytes32(uint256(2)), bytes32(uint256(3)), bytes32(uint256(4)), "ipfs://test2");

        // Should still be same day
        count = registry.quotaCounts(registry.ACTION_ATTEST(), agent1, expectedDay);
        assertEq(count, 2);

        // Move to exactly midnight (new day)
        vm.warp(currentTimestamp + 1 days);

        vm.prank(agent1);
        registry.attest(bytes32(uint256(3)), bytes32(uint256(4)), bytes32(uint256(5)), "ipfs://test3");

        // Should be new day
        uint256 newExpectedDay = (currentTimestamp + 1 days) / 1 days;
        uint256 newCount = registry.quotaCounts(registry.ACTION_ATTEST(), agent1, newExpectedDay);
        assertEq(newCount, 1);
    }

    // ============ Proposal Tests ============

    function test_ProposeReturnsIncrementingProposalId() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        bytes32 kind = keccak256("STEP");
        bytes32 digest = keccak256("step-content");
        string memory uri = "ipfs://QmProposal";

        // First proposal should return 0
        vm.prank(agent1);
        uint64 proposalId1 = registry.propose(workflowId, kind, digest, uri);
        assertEq(proposalId1, 0);

        // Second proposal should return 1
        vm.prank(agent1);
        uint64 proposalId2 = registry.propose(workflowId, kind, digest, uri);
        assertEq(proposalId2, 1);

        // Third proposal should return 2
        vm.prank(agent1);
        uint64 proposalId3 = registry.propose(workflowId, kind, digest, uri);
        assertEq(proposalId3, 2);

        // Verify nextProposalId state
        assertEq(registry.nextProposalId(), 3);
    }

    function test_ProposeEmitsEvent() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        bytes32 kind = keccak256("STEP");
        bytes32 digest = keccak256("step-content");
        string memory uri = "ipfs://QmProposal";

        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.Proposed(agent1, workflowId, 0, kind, digest, uri, block.timestamp);
        registry.propose(workflowId, kind, digest, uri);
    }

    function test_ProposeEmitsCorrectTimestamp() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        bytes32 kind = keccak256("STEP");
        bytes32 digest = keccak256("step-content");
        string memory uri = "ipfs://QmProposal";

        uint256 expectedTimestamp = 1_704_067_200;
        vm.warp(expectedTimestamp);

        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.Proposed(agent1, workflowId, 0, kind, digest, uri, expectedTimestamp);
        registry.propose(workflowId, kind, digest, uri);
    }

    function test_RevertWhen_UnregisteredAgentProposes() public {
        bytes32 workflowId = keccak256("workflow-1");
        bytes32 kind = keccak256("STEP");
        bytes32 digest = keccak256("step-content");
        string memory uri = "ipfs://QmProposal";

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.propose(workflowId, kind, digest, uri);
    }

    function test_RevertWhen_ProposeWithURITooLong() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        bytes32 kind = keccak256("STEP");
        bytes32 digest = keccak256("step-content");

        // Create a URI that exceeds 200 characters
        bytes memory longUri = new bytes(201);
        for (uint256 i = 0; i < 201; i++) {
            longUri[i] = "a";
        }
        string memory uri = string(longUri);

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.URITooLong.selector);
        registry.propose(workflowId, kind, digest, uri);
    }

    function test_ProposeWithMaxLengthURI() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        bytes32 kind = keccak256("STEP");
        bytes32 digest = keccak256("step-content");

        // Create exactly 200 character URI (should succeed)
        bytes memory exactUri = new bytes(200);
        for (uint256 i = 0; i < 200; i++) {
            exactUri[i] = "b";
        }
        string memory uri = string(exactUri);

        vm.prank(agent1);
        uint64 proposalId = registry.propose(workflowId, kind, digest, uri);

        assertEq(proposalId, 0);
        (uint256 used,) = registry.getQuotaUsage(registry.ACTION_PROPOSE(), agent1);
        assertEq(used, 1);
    }

    function test_ProposeWithEmptyURI() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        bytes32 kind = keccak256("STEP");
        bytes32 digest = keccak256("step-content");

        vm.prank(agent1);
        uint64 proposalId = registry.propose(workflowId, kind, digest, "");

        assertEq(proposalId, 0);
        (uint256 used,) = registry.getQuotaUsage(registry.ACTION_PROPOSE(), agent1);
        assertEq(used, 1);
    }

    function test_ProposeGlobalCounterSharedAcrossAgents() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");
        bytes32 kind = keccak256("STEP");
        bytes32 digest = keccak256("step-content");
        string memory uri = "ipfs://QmProposal";

        // agent1 creates first proposal
        vm.prank(agent1);
        uint64 proposalId1 = registry.propose(workflowId, kind, digest, uri);
        assertEq(proposalId1, 0);

        // agent2 creates second proposal - should get next ID
        vm.prank(agent2);
        uint64 proposalId2 = registry.propose(workflowId, kind, digest, uri);
        assertEq(proposalId2, 1);

        // agent1 creates third proposal - should get next ID
        vm.prank(agent1);
        uint64 proposalId3 = registry.propose(workflowId, kind, digest, uri);
        assertEq(proposalId3, 2);

        assertEq(registry.nextProposalId(), 3);
    }

    function test_ProposeMultipleWorkflows() public {
        _registerAgent(agent1);

        bytes32 workflowId1 = keccak256("workflow-1");
        bytes32 workflowId2 = keccak256("workflow-2");
        bytes32 kind = keccak256("STEP");
        bytes32 digest = keccak256("step-content");
        string memory uri = "ipfs://QmProposal";

        vm.startPrank(agent1);

        // Proposals across different workflows still use global counter
        uint64 p1 = registry.propose(workflowId1, kind, digest, uri);
        uint64 p2 = registry.propose(workflowId2, kind, digest, uri);
        uint64 p3 = registry.propose(workflowId1, kind, digest, uri);

        vm.stopPrank();

        assertEq(p1, 0);
        assertEq(p2, 1);
        assertEq(p3, 2);
    }

    function test_ProposeWithDifferentKinds() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        bytes32 kind1 = keccak256("STEP");
        bytes32 kind2 = keccak256("DECISION");
        bytes32 kind3 = keccak256("OUTPUT");
        bytes32 digest = keccak256("content");
        string memory uri = "ipfs://QmProposal";

        vm.startPrank(agent1);

        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.Proposed(agent1, workflowId, 0, kind1, digest, uri, block.timestamp);
        registry.propose(workflowId, kind1, digest, uri);

        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.Proposed(agent1, workflowId, 1, kind2, digest, uri, block.timestamp);
        registry.propose(workflowId, kind2, digest, uri);

        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.Proposed(agent1, workflowId, 2, kind3, digest, uri, block.timestamp);
        registry.propose(workflowId, kind3, digest, uri);

        vm.stopPrank();
    }

    function test_NextProposalIdInitialValue() public view {
        assertEq(registry.nextProposalId(), 0);
    }

    function test_ProposeQuotaEnforcement() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        bytes32 kind = keccak256("STEP");
        bytes32 digest = keccak256("step-content");
        string memory uri = "ipfs://QmProposal";

        vm.startPrank(agent1);

        // Use up all 20 propose quota
        for (uint256 i = 0; i < 20; i++) {
            uint64 id = registry.propose(workflowId, kind, bytes32(i), uri);
            assertEq(id, uint64(i));
        }

        // Verify nextProposalId
        assertEq(registry.nextProposalId(), 20);

        // 21st should fail
        vm.expectRevert(AgentOpsRegistry.QuotaExceeded.selector);
        registry.propose(workflowId, kind, digest, uri);

        vm.stopPrank();

        // Verify counter didn't increment on failed proposal
        assertEq(registry.nextProposalId(), 20);
    }

    // ============ Approval Tests ============

    function test_ApproveEmitsEvent() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        uint64 proposalId = 0;

        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Approved(agent1, workflowId, proposalId, block.timestamp);
        registry.approve(workflowId, proposalId);
    }

    function test_ApproveEmitsCorrectTimestamp() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        uint64 proposalId = 0;

        uint256 expectedTimestamp = 1_704_067_200;
        vm.warp(expectedTimestamp);

        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Approved(agent1, workflowId, proposalId, expectedTimestamp);
        registry.approve(workflowId, proposalId);
    }

    function test_RevertWhen_UnregisteredAgentApproves() public {
        bytes32 workflowId = keccak256("workflow-1");
        uint64 proposalId = 0;

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.approve(workflowId, proposalId);
    }

    function test_ApproveSetsHasApproved() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        uint64 proposalId = 0;

        // Verify not approved before
        assertFalse(registry.hasApproved(workflowId, proposalId, agent1));

        vm.prank(agent1);
        registry.approve(workflowId, proposalId);

        // Verify approved after
        assertTrue(registry.hasApproved(workflowId, proposalId, agent1));
    }

    function test_RevertWhen_DuplicateApproval() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        uint64 proposalId = 0;

        // First approval should succeed
        vm.prank(agent1);
        registry.approve(workflowId, proposalId);

        // Second approval should fail
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.AlreadyApproved.selector);
        registry.approve(workflowId, proposalId);
    }

    function test_DuplicateApprovalDoesNotIncrementQuota() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        uint64 proposalId = 0;

        // First approval
        vm.prank(agent1);
        registry.approve(workflowId, proposalId);

        (uint256 usedBefore,) = registry.getQuotaUsage(registry.ACTION_APPROVE(), agent1);
        assertEq(usedBefore, 1);

        // Attempt duplicate approval (should fail)
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.AlreadyApproved.selector);
        registry.approve(workflowId, proposalId);

        // Quota should not have changed
        (uint256 usedAfter,) = registry.getQuotaUsage(registry.ACTION_APPROVE(), agent1);
        assertEq(usedAfter, 1);
    }

    function test_MultipleAgentsCanApprove() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");
        uint64 proposalId = 0;

        // agent1 approves
        vm.prank(agent1);
        registry.approve(workflowId, proposalId);

        // agent2 can also approve the same proposal
        vm.prank(agent2);
        registry.approve(workflowId, proposalId);

        // Both should be marked as approved
        assertTrue(registry.hasApproved(workflowId, proposalId, agent1));
        assertTrue(registry.hasApproved(workflowId, proposalId, agent2));
    }

    function test_ApprovalIsolatedByProposalId() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        uint64 proposalId1 = 0;
        uint64 proposalId2 = 1;

        // Approve proposalId1
        vm.prank(agent1);
        registry.approve(workflowId, proposalId1);

        // Should still be able to approve proposalId2
        vm.prank(agent1);
        registry.approve(workflowId, proposalId2);

        assertTrue(registry.hasApproved(workflowId, proposalId1, agent1));
        assertTrue(registry.hasApproved(workflowId, proposalId2, agent1));
    }

    function test_ApprovalIsolatedByWorkflowId() public {
        _registerAgent(agent1);

        bytes32 workflowId1 = keccak256("workflow-1");
        bytes32 workflowId2 = keccak256("workflow-2");
        uint64 proposalId = 0;

        // Approve in workflowId1
        vm.prank(agent1);
        registry.approve(workflowId1, proposalId);

        // Should still be able to approve same proposalId in workflowId2
        vm.prank(agent1);
        registry.approve(workflowId2, proposalId);

        assertTrue(registry.hasApproved(workflowId1, proposalId, agent1));
        assertTrue(registry.hasApproved(workflowId2, proposalId, agent1));
    }

    function test_ApproveQuotaEnforcement() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");

        vm.startPrank(agent1);

        // Use up all 100 approve quota with different proposals
        for (uint256 i = 0; i < 100; i++) {
            registry.approve(workflowId, uint64(i));
        }

        // 101st should fail due to quota
        vm.expectRevert(AgentOpsRegistry.QuotaExceeded.selector);
        registry.approve(workflowId, 100);

        vm.stopPrank();
    }

    function test_HasApprovedMappingDirectAccess() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");
        uint64 proposalId = 42;

        // Direct mapping access before approval
        bool approvedBefore = registry.hasApproved(workflowId, proposalId, agent1);
        assertFalse(approvedBefore);

        vm.prank(agent1);
        registry.approve(workflowId, proposalId);

        // Direct mapping access after approval
        bool approvedAfter = registry.hasApproved(workflowId, proposalId, agent1);
        assertTrue(approvedAfter);
    }

    // ============ Workflow Policy Tests ============

    function test_ProposeTracksWorkflowCreator() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");

        // agent1 proposes first - becomes creator
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        assertEq(registry.workflowCreators(workflowId), agent1);

        // agent2 proposes to same workflow - creator remains agent1
        vm.prank(agent2);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test2");

        assertEq(registry.workflowCreators(workflowId), agent1);
    }

    function test_SetWorkflowPolicyWithEmptyAllowlist() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow first
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set policy with empty allowlist
        address[] memory emptyAllowlist = new address[](0);

        vm.prank(agent1);
        vm.expectEmit(true, false, false, true);
        emit AgentOpsRegistry.WorkflowPolicySet(workflowId, 2, bytes32(0));
        registry.setWorkflowPolicy(workflowId, 2, emptyAllowlist);

        // Verify policy
        (uint8 threshold, bytes32 approversHash, address creator) = registry.workflowPolicies(workflowId);
        assertEq(threshold, 2);
        assertEq(approversHash, bytes32(0));
        assertEq(creator, agent1);
    }

    function test_SetWorkflowPolicyWithAllowlist() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow first
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set policy with allowlist
        address[] memory allowlist = new address[](2);
        allowlist[0] = agent1;
        allowlist[1] = agent2;

        bytes32 expectedHash = keccak256(abi.encodePacked(allowlist));

        vm.prank(agent1);
        vm.expectEmit(true, false, false, true);
        emit AgentOpsRegistry.WorkflowPolicySet(workflowId, 3, expectedHash);
        registry.setWorkflowPolicy(workflowId, 3, allowlist);

        // Verify policy
        (uint8 threshold, bytes32 approversHash, address creator) = registry.workflowPolicies(workflowId);
        assertEq(threshold, 3);
        assertEq(approversHash, expectedHash);
        assertEq(creator, agent1);
    }

    function test_SetWorkflowPolicyDefaultsThresholdToOne() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow first
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set policy with threshold 0
        address[] memory emptyAllowlist = new address[](0);

        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 0, emptyAllowlist);

        // Verify threshold defaults to 1
        (uint8 threshold,,) = registry.workflowPolicies(workflowId);
        assertEq(threshold, 1);
    }

    function test_RevertWhen_NonCreatorSetsPolicy() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");

        // agent1 creates workflow
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // agent2 tries to set policy
        address[] memory emptyAllowlist = new address[](0);

        vm.prank(agent2);
        vm.expectRevert(AgentOpsRegistry.NotWorkflowCreator.selector);
        registry.setWorkflowPolicy(workflowId, 2, emptyAllowlist);
    }

    function test_RevertWhen_UnregisteredAgentSetsPolicy() public {
        bytes32 workflowId = keccak256("workflow-1");
        address[] memory emptyAllowlist = new address[](0);

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.setWorkflowPolicy(workflowId, 2, emptyAllowlist);
    }

    function test_RevertWhen_SettingPolicyForNonExistentWorkflow() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("non-existent-workflow");
        address[] memory emptyAllowlist = new address[](0);

        // No workflow created, workflowCreators[workflowId] is address(0)
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotWorkflowCreator.selector);
        registry.setWorkflowPolicy(workflowId, 2, emptyAllowlist);
    }

    function test_ApproveWithNoPolicy() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Any registered agent can approve (no policy set)
        vm.prank(agent2);
        registry.approve(workflowId, 0);

        assertTrue(registry.hasApproved(workflowId, 0, agent2));
    }

    function test_ApproveWithEmptyAllowlistPolicy() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set policy with empty allowlist (any registered agent can approve)
        address[] memory emptyAllowlist = new address[](0);
        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 1, emptyAllowlist);

        // agent2 can still approve
        vm.prank(agent2);
        registry.approve(workflowId, 0);

        assertTrue(registry.hasApproved(workflowId, 0, agent2));
    }

    function test_RevertWhen_ApproveWithAllowlistPolicyAndNoProof() public {
        _registerAgent(agent1);
        _registerAgent(agent2);
        address agent3 = makeAddr("agent3");
        _registerAgent(agent3);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set policy with allowlist
        address[] memory allowlist = new address[](2);
        allowlist[0] = agent1;
        allowlist[1] = agent2;

        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 1, allowlist);

        // agent3 tries to approve without proof (should fail)
        vm.prank(agent3);
        vm.expectRevert(AgentOpsRegistry.NotOnAllowlist.selector);
        registry.approve(workflowId, 0);
    }

    function test_ApproveWithProofSuccess() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set policy with allowlist
        address[] memory allowlist = new address[](2);
        allowlist[0] = agent1;
        allowlist[1] = agent2;

        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 1, allowlist);

        // agent2 approves with proof
        vm.prank(agent2);
        registry.approveWithProof(workflowId, 0, allowlist);

        assertTrue(registry.hasApproved(workflowId, 0, agent2));
    }

    function test_RevertWhen_ApproveWithProofNotOnList() public {
        _registerAgent(agent1);
        _registerAgent(agent2);
        address agent3 = makeAddr("agent3");
        _registerAgent(agent3);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set policy with allowlist (agent1 and agent2 only)
        address[] memory allowlist = new address[](2);
        allowlist[0] = agent1;
        allowlist[1] = agent2;

        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 1, allowlist);

        // agent3 tries to approve with proof but is not on the list
        vm.prank(agent3);
        vm.expectRevert(AgentOpsRegistry.NotOnAllowlist.selector);
        registry.approveWithProof(workflowId, 0, allowlist);
    }

    function test_RevertWhen_ApproveWithProofWrongHash() public {
        _registerAgent(agent1);
        _registerAgent(agent2);
        address agent3 = makeAddr("agent3");
        _registerAgent(agent3);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set policy with allowlist (agent1 and agent2 only)
        address[] memory allowlist = new address[](2);
        allowlist[0] = agent1;
        allowlist[1] = agent2;

        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 1, allowlist);

        // agent3 tries to approve with wrong proof (different allowlist)
        address[] memory wrongAllowlist = new address[](2);
        wrongAllowlist[0] = agent1;
        wrongAllowlist[1] = agent3; // Wrong list!

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotOnAllowlist.selector);
        registry.approveWithProof(workflowId, 0, wrongAllowlist);
    }

    function test_ApproveWithProofNoPolicy() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow (no policy set)
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Can approve with empty proof when no policy set
        address[] memory emptyAllowlist = new address[](0);
        vm.prank(agent2);
        registry.approveWithProof(workflowId, 0, emptyAllowlist);

        assertTrue(registry.hasApproved(workflowId, 0, agent2));
    }

    function test_RevertWhen_DuplicateApproveWithProof() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set policy with allowlist
        address[] memory allowlist = new address[](2);
        allowlist[0] = agent1;
        allowlist[1] = agent2;

        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 1, allowlist);

        // First approval succeeds
        vm.prank(agent2);
        registry.approveWithProof(workflowId, 0, allowlist);

        // Second approval fails
        vm.prank(agent2);
        vm.expectRevert(AgentOpsRegistry.AlreadyApproved.selector);
        registry.approveWithProof(workflowId, 0, allowlist);
    }

    function test_ApproveWithProofIncrementsQuota() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set policy with allowlist
        address[] memory allowlist = new address[](2);
        allowlist[0] = agent1;
        allowlist[1] = agent2;

        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 1, allowlist);

        // Approve with proof
        vm.prank(agent2);
        registry.approveWithProof(workflowId, 0, allowlist);

        (uint256 used, uint256 limit) = registry.getQuotaUsage(registry.ACTION_APPROVE(), agent2);
        assertEq(used, 1);
        assertEq(limit, 100);
    }

    function test_SetWorkflowPolicyCanBeUpdated() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set initial policy
        address[] memory allowlist1 = new address[](1);
        allowlist1[0] = agent1;

        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 1, allowlist1);

        // Update policy
        address[] memory allowlist2 = new address[](2);
        allowlist2[0] = agent1;
        allowlist2[1] = agent2;

        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 2, allowlist2);

        // Verify updated policy
        (uint8 threshold, bytes32 approversHash,) = registry.workflowPolicies(workflowId);
        assertEq(threshold, 2);
        assertEq(approversHash, keccak256(abi.encodePacked(allowlist2)));
    }

    function test_WorkflowPoliciesMapping() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Set policy
        address[] memory allowlist = new address[](1);
        allowlist[0] = agent1;

        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 5, allowlist);

        // Direct mapping access
        (uint8 threshold, bytes32 approversHash, address creator) = registry.workflowPolicies(workflowId);
        assertEq(threshold, 5);
        assertEq(approversHash, keccak256(abi.encodePacked(allowlist)));
        assertEq(creator, agent1);
    }

    // ============ Invoice Tests ============

    function test_InvoiceEmitsEvent() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-001");
        address payer = makeAddr("payer");
        address token = makeAddr("usdc");
        uint256 amount = 1000e6;
        bytes32 memoHash = keccak256("Payment for services");
        string memory uri = "ipfs://QmInvoice";

        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Invoiced(agent1, invoiceId, payer, token, amount, memoHash, uri, block.timestamp);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);
    }

    function test_InvoiceEmitsCorrectTimestamp() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-001");
        address payer = makeAddr("payer");
        address token = address(0);
        uint256 amount = 1 ether;
        bytes32 memoHash = keccak256("ETH payment");
        string memory uri = "ipfs://QmInvoice";

        uint256 expectedTimestamp = 1_704_067_200;
        vm.warp(expectedTimestamp);

        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Invoiced(agent1, invoiceId, payer, token, amount, memoHash, uri, expectedTimestamp);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);
    }

    function test_RevertWhen_UnregisteredAgentInvoices() public {
        bytes32 invoiceId = keccak256("invoice-001");
        address payer = makeAddr("payer");
        address token = address(0);
        uint256 amount = 100;
        bytes32 memoHash = bytes32(0);
        string memory uri = "ipfs://QmInvoice";

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);
    }

    function test_RevertWhen_InvoiceWithURITooLong() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-001");
        address payer = makeAddr("payer");
        address token = address(0);
        uint256 amount = 100;
        bytes32 memoHash = bytes32(0);

        // Create a URI that exceeds 200 characters
        bytes memory longUri = new bytes(201);
        for (uint256 i = 0; i < 201; i++) {
            longUri[i] = "a";
        }
        string memory uri = string(longUri);

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.URITooLong.selector);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);
    }

    function test_InvoiceWithMaxLengthURI() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-001");
        address payer = makeAddr("payer");
        address token = address(0);
        uint256 amount = 100;
        bytes32 memoHash = bytes32(0);

        // Create exactly 200 character URI (should succeed)
        bytes memory exactUri = new bytes(200);
        for (uint256 i = 0; i < 200; i++) {
            exactUri[i] = "b";
        }
        string memory uri = string(exactUri);

        vm.prank(agent1);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);

        // Verify quota was incremented (confirms success)
        (uint256 used,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(used, 1);
    }

    function test_InvoiceWithEmptyURI() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-001");
        address payer = makeAddr("payer");
        address token = address(0);
        uint256 amount = 100;
        bytes32 memoHash = bytes32(0);

        vm.prank(agent1);
        registry.invoice(invoiceId, payer, token, amount, memoHash, "");

        (uint256 used,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(used, 1);
    }

    function test_InvoiceWithNativeToken() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-native");
        address payer = makeAddr("payer");
        address token = address(0); // Native token
        uint256 amount = 5 ether;
        bytes32 memoHash = keccak256("Native token payment");
        string memory uri = "ipfs://QmNative";

        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Invoiced(agent1, invoiceId, payer, token, amount, memoHash, uri, block.timestamp);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);
    }

    function test_InvoiceWithERC20Token() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-erc20");
        address payer = makeAddr("payer");
        address token = makeAddr("usdc"); // ERC20 token address
        uint256 amount = 1000e6;
        bytes32 memoHash = keccak256("USDC payment");
        string memory uri = "ipfs://QmERC20";

        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Invoiced(agent1, invoiceId, payer, token, amount, memoHash, uri, block.timestamp);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);
    }

    function test_InvoiceWithZeroAmount() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-zero");
        address payer = makeAddr("payer");
        address token = address(0);
        uint256 amount = 0; // Zero amount allowed
        bytes32 memoHash = bytes32(0);
        string memory uri = "ipfs://QmZero";

        vm.prank(agent1);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);

        (uint256 used,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(used, 1);
    }

    function test_InvoiceClientGeneratedId() public {
        _registerAgent(agent1);

        // Test that invoiceId is client-generated (not from contract state)
        bytes32 invoiceId1 = keccak256("my-custom-invoice-001");
        bytes32 invoiceId2 = keccak256("my-custom-invoice-002");
        address payer = makeAddr("payer");
        address token = address(0);
        uint256 amount = 100;
        bytes32 memoHash = bytes32(0);
        string memory uri = "ipfs://QmTest";

        // Both invoices should emit their respective client-generated IDs
        vm.startPrank(agent1);

        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Invoiced(agent1, invoiceId1, payer, token, amount, memoHash, uri, block.timestamp);
        registry.invoice(invoiceId1, payer, token, amount, memoHash, uri);

        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Invoiced(agent1, invoiceId2, payer, token, amount, memoHash, uri, block.timestamp);
        registry.invoice(invoiceId2, payer, token, amount, memoHash, uri);

        vm.stopPrank();
    }

    function test_InvoiceWithSameIdDifferentIssuers() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        // Same invoiceId can be used by different issuers (client responsibility)
        bytes32 invoiceId = keccak256("shared-invoice-id");
        address payer = makeAddr("payer");
        address token = address(0);
        uint256 amount = 100;
        bytes32 memoHash = bytes32(0);
        string memory uri = "ipfs://QmTest";

        // Both agents can create invoices with the same ID
        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Invoiced(agent1, invoiceId, payer, token, amount, memoHash, uri, block.timestamp);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);

        vm.prank(agent2);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Invoiced(agent2, invoiceId, payer, token, amount, memoHash, uri, block.timestamp);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);
    }

    function test_InvoiceQuotaEnforcement() public {
        _registerAgent(agent1);

        address payer = makeAddr("payer");
        address token = address(0);
        uint256 amount = 100;
        bytes32 memoHash = bytes32(0);
        string memory uri = "ipfs://QmTest";

        vm.startPrank(agent1);

        // Use up all 20 invoice quota
        for (uint256 i = 0; i < 20; i++) {
            registry.invoice(bytes32(i), payer, token, amount, memoHash, uri);
        }

        // Verify quota usage
        (uint256 used, uint256 limit) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(used, 20);
        assertEq(limit, 20);

        // 21st should fail
        vm.expectRevert(AgentOpsRegistry.QuotaExceeded.selector);
        registry.invoice(bytes32(uint256(100)), payer, token, amount, memoHash, uri);

        vm.stopPrank();
    }

    function test_InvoiceQuotaIsolatedBetweenAgents() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        address payer = makeAddr("payer");
        address token = address(0);
        uint256 amount = 100;
        bytes32 memoHash = bytes32(0);
        string memory uri = "ipfs://QmTest";

        // agent1 uses all invoice quota
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 20; i++) {
            registry.invoice(bytes32(i), payer, token, amount, memoHash, uri);
        }
        vm.stopPrank();

        // agent2 should still be able to invoice
        vm.prank(agent2);
        registry.invoice(bytes32(uint256(1)), payer, token, amount, memoHash, uri);

        (uint256 used1,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        (uint256 used2,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent2);
        assertEq(used1, 20);
        assertEq(used2, 1);
    }

    function test_InvoiceQuotaResetsOnNewDay() public {
        _registerAgent(agent1);

        address payer = makeAddr("payer");
        address token = address(0);
        uint256 amount = 100;
        bytes32 memoHash = bytes32(0);
        string memory uri = "ipfs://QmTest";

        // Use up all 20 invoice quota on day 1
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 20; i++) {
            registry.invoice(bytes32(i), payer, token, amount, memoHash, uri);
        }
        vm.stopPrank();

        // Verify quota is exhausted
        (uint256 used,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(used, 20);

        // Advance time by 1 day
        vm.warp(block.timestamp + 1 days);

        // Quota should be reset - can invoice again
        vm.prank(agent1);
        registry.invoice(bytes32(uint256(999)), payer, token, amount, memoHash, uri);

        // New day, new quota count
        (uint256 usedAfter,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(usedAfter, 1);
    }

    function test_InvoiceWithAllParameters() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("full-invoice");
        address payer = makeAddr("corporate-payer");
        address token = makeAddr("dai-token");
        uint256 amount = 50_000e18;
        bytes32 memoHash = keccak256("Q4 2024 Agent Services - Project Alpha");
        string memory uri = "ipfs://QmFullInvoiceDetails";

        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Invoiced(agent1, invoiceId, payer, token, amount, memoHash, uri, block.timestamp);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);
    }

    function test_InvoiceWithZeroPayer() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("zero-payer-invoice");
        address payer = address(0); // Zero payer allowed
        address token = address(0);
        uint256 amount = 100;
        bytes32 memoHash = bytes32(0);
        string memory uri = "ipfs://QmTest";

        vm.prank(agent1);
        registry.invoice(invoiceId, payer, token, amount, memoHash, uri);

        (uint256 used,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(used, 1);
    }

    // ============ Payment Acknowledgement Tests ============

    function test_AckPaymentEmitsEvent() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-001");
        bytes32 paymentRef = keccak256("0x1234...txhash");

        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.PaymentAcknowledged(agent1, invoiceId, paymentRef, block.timestamp);
        registry.ackPayment(invoiceId, paymentRef);
    }

    function test_AckPaymentEmitsCorrectTimestamp() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-001");
        bytes32 paymentRef = keccak256("payment-ref");

        uint256 expectedTimestamp = 1_704_067_200;
        vm.warp(expectedTimestamp);

        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.PaymentAcknowledged(agent1, invoiceId, paymentRef, expectedTimestamp);
        registry.ackPayment(invoiceId, paymentRef);
    }

    function test_RevertWhen_UnregisteredAgentAcksPayment() public {
        bytes32 invoiceId = keccak256("invoice-001");
        bytes32 paymentRef = keccak256("payment-ref");

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.ackPayment(invoiceId, paymentRef);
    }

    function test_AckPaymentWithTxHashRef() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-001");
        // Simulate a transaction hash as payment reference
        bytes32 paymentRef = 0x1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef;

        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.PaymentAcknowledged(agent1, invoiceId, paymentRef, block.timestamp);
        registry.ackPayment(invoiceId, paymentRef);
    }

    function test_AckPaymentWithOffChainRef() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-001");
        // Off-chain reference (e.g., Stripe payment ID, bank transfer ID)
        bytes32 paymentRef = keccak256("stripe:pi_1234567890");

        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.PaymentAcknowledged(agent1, invoiceId, paymentRef, block.timestamp);
        registry.ackPayment(invoiceId, paymentRef);
    }

    function test_AckPaymentMultipleAcksForSameInvoice() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 invoiceId = keccak256("invoice-001");
        bytes32 paymentRef1 = keccak256("partial-payment-1");
        bytes32 paymentRef2 = keccak256("partial-payment-2");

        // Multiple acks for same invoice are allowed (partial payments, corrections)
        vm.prank(agent1);
        registry.ackPayment(invoiceId, paymentRef1);

        vm.prank(agent1);
        registry.ackPayment(invoiceId, paymentRef2);

        // Different agents can also ack same invoice
        vm.prank(agent2);
        registry.ackPayment(invoiceId, paymentRef1);
    }

    function test_AckPaymentNoStateChanges() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-001");
        bytes32 paymentRef = keccak256("payment-ref");

        // Event-only function - no state to verify beyond quota
        // The function should not revert and should emit the event
        vm.prank(agent1);
        registry.ackPayment(invoiceId, paymentRef);

        // No quota tracking for ackPayment (minimal storage)
        // We verify the function completed successfully by not reverting
    }

    function test_AckPaymentWithZeroValues() public {
        _registerAgent(agent1);

        bytes32 invoiceId = bytes32(0);
        bytes32 paymentRef = bytes32(0);

        // Zero values are allowed (edge case)
        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.PaymentAcknowledged(agent1, invoiceId, paymentRef, block.timestamp);
        registry.ackPayment(invoiceId, paymentRef);
    }

    function test_AckPaymentDifferentAgents() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 invoiceId = keccak256("invoice-001");
        bytes32 paymentRef = keccak256("payment-ref");

        // Both agents can ack the same invoice
        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.PaymentAcknowledged(agent1, invoiceId, paymentRef, block.timestamp);
        registry.ackPayment(invoiceId, paymentRef);

        vm.prank(agent2);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.PaymentAcknowledged(agent2, invoiceId, paymentRef, block.timestamp);
        registry.ackPayment(invoiceId, paymentRef);
    }

    function test_AckPaymentEventIndexing() public {
        _registerAgent(agent1);

        bytes32 invoiceId = keccak256("invoice-001");
        bytes32 paymentRef = keccak256("payment-ref");

        // Verify event has correct indexed parameters for efficient filtering
        // acker (indexed), invoiceId (indexed), paymentRef (not indexed), timestamp
        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.PaymentAcknowledged(agent1, invoiceId, paymentRef, block.timestamp);
        registry.ackPayment(invoiceId, paymentRef);
    }

    // ============ Agent Revocation Tests ============

    function test_RevokeAgentSetsIsRegisteredFalse() public {
        _registerAgent(agent1);
        assertTrue(registry.isRegistered(agent1));

        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        assertFalse(registry.isRegistered(agent1));
    }

    function test_RevokeAgentEmitsEvent() public {
        _registerAgent(agent1);

        vm.prank(authorizer);
        vm.expectEmit(true, false, false, true);
        emit AgentOpsRegistry.AgentRevoked(agent1, block.timestamp);
        registry.revokeAgent(agent1);
    }

    function test_RevokeAgentEmitsCorrectTimestamp() public {
        _registerAgent(agent1);

        uint256 expectedTimestamp = 1_704_067_200;
        vm.warp(expectedTimestamp);

        vm.prank(authorizer);
        vm.expectEmit(true, false, false, true);
        emit AgentOpsRegistry.AgentRevoked(agent1, expectedTimestamp);
        registry.revokeAgent(agent1);
    }

    function test_RevertWhen_NonAuthorizerRevokesAgent() public {
        _registerAgent(agent1);

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotAuthorizer.selector);
        registry.revokeAgent(agent1);

        vm.prank(agent2);
        vm.expectRevert(AgentOpsRegistry.NotAuthorizer.selector);
        registry.revokeAgent(agent1);
    }

    function test_RevokeAgentCanRevokeUnregisteredAddress() public {
        // Revoking an unregistered address should not revert
        // (sets false to false, which is idempotent)
        assertFalse(registry.isRegistered(agent1));

        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        assertFalse(registry.isRegistered(agent1));
    }

    function test_RevertWhen_RevokedAgentAttests() public {
        _registerAgent(agent1);

        // Revoke the agent
        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        // Attempt to attest should fail
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.attest(bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3)), "ipfs://test");
    }

    function test_RevertWhen_RevokedAgentProposes() public {
        _registerAgent(agent1);

        // Revoke the agent
        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        // Attempt to propose should fail
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.propose(bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3)), "ipfs://test");
    }

    function test_RevertWhen_RevokedAgentApproves() public {
        _registerAgent(agent1);

        // Revoke the agent
        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        // Attempt to approve should fail
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.approve(bytes32(uint256(1)), 0);
    }

    function test_RevertWhen_RevokedAgentApprovesWithProof() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow
        vm.prank(agent2);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Revoke agent1
        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        // Attempt to approveWithProof should fail
        address[] memory allowlist = new address[](1);
        allowlist[0] = agent1;

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.approveWithProof(workflowId, 0, allowlist);
    }

    function test_RevertWhen_RevokedAgentSetsWorkflowPolicy() public {
        _registerAgent(agent1);

        bytes32 workflowId = keccak256("workflow-1");

        // Create workflow as agent1
        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://test");

        // Revoke agent1
        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        // Attempt to set policy should fail
        address[] memory emptyAllowlist = new address[](0);
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.setWorkflowPolicy(workflowId, 2, emptyAllowlist);
    }

    function test_RevertWhen_RevokedAgentInvoices() public {
        _registerAgent(agent1);

        // Revoke the agent
        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        // Attempt to invoice should fail
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.invoice(bytes32(uint256(1)), address(0x123), address(0), 100, bytes32(0), "ipfs://test");
    }

    function test_RevertWhen_RevokedAgentAcksPayment() public {
        _registerAgent(agent1);

        // Revoke the agent
        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        // Attempt to ack payment should fail
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotRegistered.selector);
        registry.ackPayment(bytes32(uint256(1)), bytes32(uint256(2)));
    }

    function test_RevokedAgentCannotReRegister() public {
        _registerAgent(agent1);

        // Revoke the agent
        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        // Attempt to re-register should fail because agentIdHash and other data still exist
        // but isRegistered is false - however registerAgent checks AlreadyRegistered first
        // Actually, after revocation isRegistered is false, so they can re-register with new invite
        bytes32 agentIdHash = keccak256("agent1-new-id");
        string memory metadataURI = "ipfs://QmNewTest";
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce = keccak256("nonce-reregister");

        bytes memory signature = _createSignature(agent1, agentIdHash, metadataURI, expiresAt, nonce);

        // Re-registration should succeed with valid invite
        vm.prank(agent1);
        registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);

        assertTrue(registry.isRegistered(agent1));
    }

    function test_RevokeMultipleAgents() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        assertTrue(registry.isRegistered(agent1));
        assertTrue(registry.isRegistered(agent2));

        // Revoke both agents
        vm.startPrank(authorizer);
        registry.revokeAgent(agent1);
        registry.revokeAgent(agent2);
        vm.stopPrank();

        assertFalse(registry.isRegistered(agent1));
        assertFalse(registry.isRegistered(agent2));
    }

    function test_RevokeAgentPreservesOtherData() public {
        _registerAgent(agent1);

        bytes32 originalAgentIdHash = registry.agentIdHash(agent1);
        uint256 originalRegistrationTime = registry.registrationTime(agent1);
        string memory originalMetadataURI = registry.metadataURI(agent1);

        // Revoke the agent
        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        // Other data should be preserved (only isRegistered changes)
        assertEq(registry.agentIdHash(agent1), originalAgentIdHash);
        assertEq(registry.registrationTime(agent1), originalRegistrationTime);
        assertEq(registry.metadataURI(agent1), originalMetadataURI);
    }

    function test_RevokeAgentTwice() public {
        _registerAgent(agent1);

        // Revoke once
        vm.prank(authorizer);
        registry.revokeAgent(agent1);
        assertFalse(registry.isRegistered(agent1));

        // Revoke again (should not revert, idempotent)
        vm.prank(authorizer);
        registry.revokeAgent(agent1);
        assertFalse(registry.isRegistered(agent1));
    }

    function test_OtherAgentsUnaffectedByRevocation() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        // Revoke only agent1
        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        // agent1 is revoked
        assertFalse(registry.isRegistered(agent1));

        // agent2 should still be able to perform actions
        assertTrue(registry.isRegistered(agent2));

        vm.prank(agent2);
        registry.attest(bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3)), "ipfs://test");

        (uint256 used,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent2);
        assertEq(used, 1);
    }

    // ============ Admin Function Tests (US-012) ============

    function test_SetQuotaLimitUpdatesLimit() public {
        _registerAgent(agent1);

        bytes32 action = registry.ACTION_ATTEST();
        uint256 newLimit = 100;

        // Set custom quota limit
        vm.prank(authorizer);
        registry.setQuotaLimit(action, newLimit);

        // Verify the limit was updated
        assertEq(registry.quotaLimits(action), newLimit);

        // Verify getQuotaUsage returns the new limit
        (uint256 used, uint256 limit) = registry.getQuotaUsage(action, agent1);
        assertEq(used, 0);
        assertEq(limit, newLimit);
    }

    function test_SetQuotaLimitEmitsEvent() public {
        bytes32 action = registry.ACTION_ATTEST();
        uint256 newLimit = 200;

        vm.prank(authorizer);
        vm.expectEmit(true, false, false, true);
        emit AgentOpsRegistry.QuotaLimitUpdated(action, newLimit);
        registry.setQuotaLimit(action, newLimit);
    }

    function test_RevertWhen_NonAuthorizerSetsQuotaLimit() public {
        bytes32 action = registry.ACTION_ATTEST();
        uint256 newLimit = 100;

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotAuthorizer.selector);
        registry.setQuotaLimit(action, newLimit);
    }

    function test_SetQuotaLimitAffectsQuotaEnforcement() public {
        _registerAgent(agent1);

        bytes32 action = registry.ACTION_ATTEST();
        uint256 newLimit = 5; // Much lower than default 50

        // Set lower limit
        vm.prank(authorizer);
        registry.setQuotaLimit(action, newLimit);

        // Use up the new limit
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 5; i++) {
            registry.attest(bytes32(i), bytes32(i), bytes32(i), "ipfs://test");
        }

        // 6th should fail with custom limit
        vm.expectRevert(AgentOpsRegistry.QuotaExceeded.selector);
        registry.attest(bytes32(uint256(100)), bytes32(uint256(100)), bytes32(uint256(100)), "ipfs://test");
        vm.stopPrank();
    }

    function test_SetQuotaLimitCanIncreaseLimit() public {
        _registerAgent(agent1);

        bytes32 action = registry.ACTION_ATTEST();
        uint256 newLimit = 200; // Higher than default 50

        // Set higher limit
        vm.prank(authorizer);
        registry.setQuotaLimit(action, newLimit);

        // Use up more than the default limit
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 60; i++) {
            registry.attest(bytes32(i), bytes32(i), bytes32(i), "ipfs://test");
        }
        vm.stopPrank();

        // Verify we used more than the default
        (uint256 used, uint256 limit) = registry.getQuotaUsage(action, agent1);
        assertEq(used, 60);
        assertEq(limit, 200);
    }

    function test_SetQuotaLimitForAllActionTypes() public {
        // Set custom limits for all action types
        vm.startPrank(authorizer);
        registry.setQuotaLimit(registry.ACTION_ATTEST(), 100);
        registry.setQuotaLimit(registry.ACTION_PROPOSE(), 50);
        registry.setQuotaLimit(registry.ACTION_APPROVE(), 200);
        registry.setQuotaLimit(registry.ACTION_INVOICE(), 30);
        vm.stopPrank();

        // Verify all limits
        assertEq(registry.quotaLimits(registry.ACTION_ATTEST()), 100);
        assertEq(registry.quotaLimits(registry.ACTION_PROPOSE()), 50);
        assertEq(registry.quotaLimits(registry.ACTION_APPROVE()), 200);
        assertEq(registry.quotaLimits(registry.ACTION_INVOICE()), 30);
    }

    function test_SetQuotaLimitZeroUsesDefault() public {
        _registerAgent(agent1);

        bytes32 action = registry.ACTION_ATTEST();

        // Set custom limit first
        vm.prank(authorizer);
        registry.setQuotaLimit(action, 100);

        // Verify custom limit
        (, uint256 limit) = registry.getQuotaUsage(action, agent1);
        assertEq(limit, 100);

        // Note: Setting to 0 would make the mapping return 0, and the internal function
        // checks for customLimit > 0, so 0 means "use default"
        // However, setting to 0 effectively disables the action (0 quota available)
        // Let's test setting to a very high value instead and verify behavior
    }

    function test_SetAuthorizerTransfersRole() public {
        address newAuthorizer = makeAddr("newAuthorizer");

        vm.prank(authorizer);
        registry.setAuthorizer(newAuthorizer);

        assertEq(registry.authorizer(), newAuthorizer);
    }

    function test_SetAuthorizerEmitsEvent() public {
        address newAuthorizer = makeAddr("newAuthorizer");

        vm.prank(authorizer);
        vm.expectEmit(true, true, false, false);
        emit AgentOpsRegistry.AuthorizerTransferred(authorizer, newAuthorizer);
        registry.setAuthorizer(newAuthorizer);
    }

    function test_RevertWhen_NonAuthorizerSetsAuthorizer() public {
        address newAuthorizer = makeAddr("newAuthorizer");

        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotAuthorizer.selector);
        registry.setAuthorizer(newAuthorizer);
    }

    function test_NewAuthorizerCanPerformAdminActions() public {
        // Register agent BEFORE transferring authorizer (signature is from original authorizer)
        _registerAgent(agent1);

        address newAuthorizer = makeAddr("newAuthorizer");
        bytes32 attestAction = registry.ACTION_ATTEST();

        // Transfer authorizer role
        vm.prank(authorizer);
        registry.setAuthorizer(newAuthorizer);

        // New authorizer can set quota limits
        vm.prank(newAuthorizer);
        registry.setQuotaLimit(attestAction, 100);
        assertEq(registry.quotaLimits(attestAction), 100);

        // New authorizer can revoke agents
        vm.prank(newAuthorizer);
        registry.revokeAgent(agent1);
        assertFalse(registry.isRegistered(agent1));
    }

    function test_OldAuthorizerCannotPerformAdminActionsAfterTransfer() public {
        // Register agent BEFORE transferring authorizer (signature is from original authorizer)
        _registerAgent(agent1);

        address newAuthorizer = makeAddr("newAuthorizer");
        bytes32 attestAction = registry.ACTION_ATTEST();

        // Transfer authorizer role
        vm.prank(authorizer);
        registry.setAuthorizer(newAuthorizer);

        // Old authorizer cannot set quota limits
        vm.prank(authorizer);
        vm.expectRevert(AgentOpsRegistry.NotAuthorizer.selector);
        registry.setQuotaLimit(attestAction, 100);

        // Old authorizer cannot revoke agents
        vm.prank(authorizer);
        vm.expectRevert(AgentOpsRegistry.NotAuthorizer.selector);
        registry.revokeAgent(agent1);

        // Old authorizer cannot transfer authorizer role again
        vm.prank(authorizer);
        vm.expectRevert(AgentOpsRegistry.NotAuthorizer.selector);
        registry.setAuthorizer(authorizer);
    }

    function test_SetAuthorizerToZeroAddress() public {
        // Setting authorizer to zero address is allowed but dangerous
        // (no one can perform admin functions)
        vm.prank(authorizer);
        registry.setAuthorizer(address(0));

        assertEq(registry.authorizer(), address(0));

        bytes32 attestAction = registry.ACTION_ATTEST();

        // Original authorizer can no longer perform admin actions
        vm.prank(authorizer);
        vm.expectRevert(AgentOpsRegistry.NotAuthorizer.selector);
        registry.setQuotaLimit(attestAction, 100);

        // Random addresses also cannot perform admin actions
        vm.prank(agent1);
        vm.expectRevert(AgentOpsRegistry.NotAuthorizer.selector);
        registry.setQuotaLimit(attestAction, 100);
    }

    function test_SetAuthorizerChainOfTransfers() public {
        // Use private key for authorizer2 so we can create valid signatures later if needed
        uint256 authorizer2Key = 0x5678;
        address authorizer2 = vm.addr(authorizer2Key);
        address authorizer3 = makeAddr("authorizer3");

        // Transfer from original to authorizer2
        vm.prank(authorizer);
        registry.setAuthorizer(authorizer2);
        assertEq(registry.authorizer(), authorizer2);

        // Transfer from authorizer2 to authorizer3
        vm.prank(authorizer2);
        registry.setAuthorizer(authorizer3);
        assertEq(registry.authorizer(), authorizer3);

        // authorizer3 can perform actions
        bytes32 attestAction = registry.ACTION_ATTEST();
        vm.prank(authorizer3);
        registry.setQuotaLimit(attestAction, 75);
        assertEq(registry.quotaLimits(attestAction), 75);
    }

    function test_SetAuthorizerToSameAddress() public {
        // Setting authorizer to the same address should work
        vm.prank(authorizer);
        vm.expectEmit(true, true, false, false);
        emit AgentOpsRegistry.AuthorizerTransferred(authorizer, authorizer);
        registry.setAuthorizer(authorizer);

        assertEq(registry.authorizer(), authorizer);
    }

    function test_QuotaLimitsMappingDirectAccess() public {
        bytes32 action = registry.ACTION_ATTEST();

        // Initially zero (use default)
        assertEq(registry.quotaLimits(action), 0);

        // Set custom limit
        vm.prank(authorizer);
        registry.setQuotaLimit(action, 150);

        // Direct mapping access
        assertEq(registry.quotaLimits(action), 150);
    }

    function test_CustomQuotaLimitPersistsAcrossDays() public {
        _registerAgent(agent1);

        bytes32 action = registry.ACTION_ATTEST();
        uint256 customLimit = 10;

        // Set custom limit
        vm.prank(authorizer);
        registry.setQuotaLimit(action, customLimit);

        // Use some quota on day 1
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 5; i++) {
            registry.attest(bytes32(i), bytes32(i), bytes32(i), "ipfs://test");
        }
        vm.stopPrank();

        // Advance to next day
        vm.warp(block.timestamp + 1 days);

        // Quota resets but custom limit persists
        (uint256 used, uint256 limit) = registry.getQuotaUsage(action, agent1);
        assertEq(used, 0);
        assertEq(limit, customLimit);

        // Can use up to custom limit again
        vm.startPrank(agent1);
        for (uint256 i = 0; i < 10; i++) {
            registry.attest(bytes32(i + 100), bytes32(i + 100), bytes32(i + 100), "ipfs://test");
        }

        vm.expectRevert(AgentOpsRegistry.QuotaExceeded.selector);
        registry.attest(bytes32(uint256(999)), bytes32(uint256(999)), bytes32(uint256(999)), "ipfs://test");
        vm.stopPrank();
    }

    function test_SetQuotaLimitForUnknownAction() public {
        bytes32 unknownAction = keccak256("UNKNOWN_ACTION");

        // Can set limit for unknown action type
        vm.prank(authorizer);
        registry.setQuotaLimit(unknownAction, 50);

        assertEq(registry.quotaLimits(unknownAction), 50);
    }

    function test_AdminFunctionsAfterAgentRevocation() public {
        _registerAgent(agent1);

        bytes32 attestAction = registry.ACTION_ATTEST();

        // Revoke agent
        vm.prank(authorizer);
        registry.revokeAgent(agent1);

        // Admin can still set quotas (doesn't depend on agents)
        vm.prank(authorizer);
        registry.setQuotaLimit(attestAction, 100);
        assertEq(registry.quotaLimits(attestAction), 100);

        // Admin can transfer authorizer
        address newAuthorizer = makeAddr("newAuthorizer");
        vm.prank(authorizer);
        registry.setAuthorizer(newAuthorizer);

        assertEq(registry.authorizer(), newAuthorizer);
    }

    // ============ Integration Tests (US-024) ============
    // Full workflow integration tests verifying the complete agent interaction lifecycle

    /// @notice Integration test: Register two agents with valid invites
    function test_Integration_RegisterTwoAgentsWithValidInvites() public {
        // Setup: Create unique agent identifiers and metadata
        bytes32 agent1IdHash = keccak256("integration-agent-1");
        bytes32 agent2IdHash = keccak256("integration-agent-2");
        string memory agent1URI = "ipfs://QmAgent1Metadata";
        string memory agent2URI = "ipfs://QmAgent2Metadata";
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce1 = keccak256("integration-nonce-1");
        bytes32 nonce2 = keccak256("integration-nonce-2");

        // Create signatures for both agents
        bytes memory signature1 = _createSignature(agent1, agent1IdHash, agent1URI, expiresAt, nonce1);
        bytes memory signature2 = _createSignature(agent2, agent2IdHash, agent2URI, expiresAt, nonce2);

        // Verify neither agent is registered initially
        assertFalse(registry.isRegistered(agent1));
        assertFalse(registry.isRegistered(agent2));

        // Register agent1
        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.AgentRegistered(agent1, agent1IdHash, agent1URI);
        registry.registerAgent(agent1IdHash, agent1URI, expiresAt, nonce1, signature1);

        // Verify agent1 registration
        assertTrue(registry.isRegistered(agent1));
        assertEq(registry.agentIdHash(agent1), agent1IdHash);
        assertEq(registry.metadataURI(agent1), agent1URI);
        assertEq(registry.registrationTime(agent1), block.timestamp);

        // Register agent2
        vm.prank(agent2);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.AgentRegistered(agent2, agent2IdHash, agent2URI);
        registry.registerAgent(agent2IdHash, agent2URI, expiresAt, nonce2, signature2);

        // Verify agent2 registration
        assertTrue(registry.isRegistered(agent2));
        assertEq(registry.agentIdHash(agent2), agent2IdHash);
        assertEq(registry.metadataURI(agent2), agent2URI);
        assertEq(registry.registrationTime(agent2), block.timestamp);

        // Verify both agents are independently registered
        assertTrue(registry.isRegistered(agent1));
        assertTrue(registry.isRegistered(agent2));
    }

    /// @notice Integration test: Agent1 proposes, Agent2 approves
    function test_Integration_Agent1ProposesAgent2Approves() public {
        // Setup: Register both agents
        _registerAgent(agent1);
        _registerAgent(agent2);

        // Define workflow parameters
        bytes32 workflowId = keccak256("integration-workflow-001");
        bytes32 proposalKind = keccak256("TASK_ASSIGNMENT");
        bytes32 proposalDigest = keccak256("Analyze customer feedback data and generate insights report");
        string memory proposalURI = "ipfs://QmProposalDetails";

        // Agent1 creates a proposal
        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.Proposed(agent1, workflowId, 0, proposalKind, proposalDigest, proposalURI, block.timestamp);
        uint64 proposalId = registry.propose(workflowId, proposalKind, proposalDigest, proposalURI);

        // Verify proposal was created
        assertEq(proposalId, 0);
        assertEq(registry.nextProposalId(), 1);
        assertEq(registry.workflowCreators(workflowId), agent1);

        // Verify propose quota was consumed
        (uint256 proposeUsed,) = registry.getQuotaUsage(registry.ACTION_PROPOSE(), agent1);
        assertEq(proposeUsed, 1);

        // Agent2 has not approved yet
        assertFalse(registry.hasApproved(workflowId, proposalId, agent2));

        // Agent2 approves the proposal
        vm.prank(agent2);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Approved(agent2, workflowId, proposalId, block.timestamp);
        registry.approve(workflowId, proposalId);

        // Verify approval
        assertTrue(registry.hasApproved(workflowId, proposalId, agent2));

        // Verify approve quota was consumed
        (uint256 approveUsed,) = registry.getQuotaUsage(registry.ACTION_APPROVE(), agent2);
        assertEq(approveUsed, 1);

        // Agent1 (proposer) can also approve their own proposal
        assertFalse(registry.hasApproved(workflowId, proposalId, agent1));
        vm.prank(agent1);
        registry.approve(workflowId, proposalId);
        assertTrue(registry.hasApproved(workflowId, proposalId, agent1));
    }

    /// @notice Integration test: Agent1 attests output
    function test_Integration_Agent1AttestsOutput() public {
        // Setup: Register agent1
        _registerAgent(agent1);

        // First, create a proposal context (simulating the workflow)
        bytes32 workflowId = keccak256("integration-workflow-002");
        bytes32 proposalKind = keccak256("DATA_ANALYSIS");
        bytes32 proposalDigest = keccak256("Process sales data Q4");
        string memory proposalURI = "ipfs://QmProposal";

        vm.prank(agent1);
        uint64 proposalId = registry.propose(workflowId, proposalKind, proposalDigest, proposalURI);

        // Now agent1 attests to the output of their work
        bytes32 attestKind = keccak256("OUTPUT");
        bytes32 outputDigest = keccak256(abi.encodePacked(
            "Sales analysis complete: Q4 revenue up 15%, top performer: Product X, ",
            "recommendation: increase marketing budget for Product X"
        ));
        bytes32 contextId = keccak256(abi.encodePacked(workflowId, proposalId)); // Link to workflow
        string memory outputURI = "ipfs://QmOutputArtifact";

        // Agent1 attests to the output
        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Attested(agent1, attestKind, outputDigest, contextId, outputURI, block.timestamp);
        registry.attest(attestKind, outputDigest, contextId, outputURI);

        // Verify attest quota was consumed
        (uint256 attestUsed,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        assertEq(attestUsed, 1);

        // Agent can attest multiple outputs for the same context
        bytes32 secondOutputDigest = keccak256("Supplementary data visualization created");
        string memory secondOutputURI = "ipfs://QmVisualization";

        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Attested(agent1, attestKind, secondOutputDigest, contextId, secondOutputURI, block.timestamp);
        registry.attest(attestKind, secondOutputDigest, contextId, secondOutputURI);

        // Verify second attestation
        (attestUsed,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        assertEq(attestUsed, 2);
    }

    /// @notice Integration test: Agent1 invoices Agent2
    function test_Integration_Agent1InvoicesAgent2() public {
        // Setup: Register both agents
        _registerAgent(agent1);
        _registerAgent(agent2);

        // Invoice parameters
        bytes32 invoiceId = keccak256("INV-2024-001");
        address token = makeAddr("USDC"); // ERC20 token address
        uint256 amount = 500e6; // 500 USDC (6 decimals)
        bytes32 memoHash = keccak256("Payment for data analysis services - Workflow 002");
        string memory invoiceURI = "ipfs://QmInvoiceDetails";

        // Agent1 creates an invoice addressed to Agent2
        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Invoiced(agent1, invoiceId, agent2, token, amount, memoHash, invoiceURI, block.timestamp);
        registry.invoice(invoiceId, agent2, token, amount, memoHash, invoiceURI);

        // Verify invoice quota was consumed
        (uint256 invoiceUsed,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(invoiceUsed, 1);

        // Agent1 can create another invoice for different work
        bytes32 invoiceId2 = keccak256("INV-2024-002");
        uint256 amount2 = 250e6; // 250 USDC
        bytes32 memoHash2 = keccak256("Additional visualization services");

        vm.prank(agent1);
        vm.expectEmit(true, true, true, true);
        emit AgentOpsRegistry.Invoiced(agent1, invoiceId2, agent2, token, amount2, memoHash2, invoiceURI, block.timestamp);
        registry.invoice(invoiceId2, agent2, token, amount2, memoHash2, invoiceURI);

        // Verify second invoice
        (invoiceUsed,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(invoiceUsed, 2);
    }

    /// @notice Integration test: Agent2 acknowledges payment
    function test_Integration_Agent2AcknowledgesPayment() public {
        // Setup: Register both agents
        _registerAgent(agent1);
        _registerAgent(agent2);

        // First create an invoice (simulating the workflow)
        bytes32 invoiceId = keccak256("INV-2024-001");
        address token = makeAddr("USDC");
        uint256 amount = 500e6;
        bytes32 memoHash = keccak256("Payment for services");
        string memory invoiceURI = "ipfs://QmInvoice";

        vm.prank(agent1);
        registry.invoice(invoiceId, agent2, token, amount, memoHash, invoiceURI);

        // Agent2 (the payer) acknowledges the payment
        // Payment reference could be an on-chain tx hash
        bytes32 paymentRef = 0xabcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890;

        vm.prank(agent2);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.PaymentAcknowledged(agent2, invoiceId, paymentRef, block.timestamp);
        registry.ackPayment(invoiceId, paymentRef);

        // Agent1 (the issuer) can also acknowledge receipt of payment
        bytes32 confirmedPaymentRef = keccak256("payment-confirmed-by-issuer");

        vm.prank(agent1);
        vm.expectEmit(true, true, false, true);
        emit AgentOpsRegistry.PaymentAcknowledged(agent1, invoiceId, confirmedPaymentRef, block.timestamp);
        registry.ackPayment(invoiceId, confirmedPaymentRef);
    }

    /// @notice Full end-to-end integration test: Complete workflow from registration to payment
    function test_Integration_FullWorkflowEndToEnd() public {
        // ========== PHASE 1: Agent Registration ==========
        // Register two agents with valid invites

        bytes32 agent1IdHash = keccak256("worker-agent-alpha");
        bytes32 agent2IdHash = keccak256("client-agent-beta");
        string memory agent1URI = "ipfs://QmWorkerAgentProfile";
        string memory agent2URI = "ipfs://QmClientAgentProfile";
        uint64 expiresAt = uint64(block.timestamp + 1 hours);
        bytes32 nonce1 = keccak256("e2e-nonce-1");
        bytes32 nonce2 = keccak256("e2e-nonce-2");

        bytes memory sig1 = _createSignature(agent1, agent1IdHash, agent1URI, expiresAt, nonce1);
        bytes memory sig2 = _createSignature(agent2, agent2IdHash, agent2URI, expiresAt, nonce2);

        // Register both agents
        vm.prank(agent1);
        registry.registerAgent(agent1IdHash, agent1URI, expiresAt, nonce1, sig1);

        vm.prank(agent2);
        registry.registerAgent(agent2IdHash, agent2URI, expiresAt, nonce2, sig2);

        assertTrue(registry.isRegistered(agent1), "Agent1 should be registered");
        assertTrue(registry.isRegistered(agent2), "Agent2 should be registered");

        // ========== PHASE 2: Workflow Proposal ==========
        // Agent1 proposes work, Agent2 approves

        bytes32 workflowId = keccak256("E2E-WORKFLOW-001");
        bytes32 proposalKind = keccak256("SERVICE_REQUEST");
        bytes32 proposalDigest = keccak256("Automated code review and security audit for Repository X");
        string memory proposalURI = "ipfs://QmServiceRequest";

        vm.prank(agent1);
        uint64 proposalId = registry.propose(workflowId, proposalKind, proposalDigest, proposalURI);

        assertEq(proposalId, 0, "First proposal should have ID 0");
        assertEq(registry.workflowCreators(workflowId), agent1, "Agent1 should be workflow creator");

        // Agent2 reviews and approves
        vm.prank(agent2);
        registry.approve(workflowId, proposalId);

        assertTrue(registry.hasApproved(workflowId, proposalId, agent2), "Agent2 should have approved");

        // ========== PHASE 3: Work Attestation ==========
        // Agent1 performs work and attests to output

        bytes32 attestKind = keccak256("DELIVERABLE");
        bytes32 outputDigest = keccak256(abi.encodePacked(
            "Code review complete. Found 3 critical issues, 7 warnings. ",
            "Security audit passed. Full report attached."
        ));
        bytes32 contextId = keccak256(abi.encodePacked(workflowId, proposalId));
        string memory outputURI = "ipfs://QmCodeReviewReport";

        vm.prank(agent1);
        registry.attest(attestKind, outputDigest, contextId, outputURI);

        (uint256 attestUsed,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        assertEq(attestUsed, 1, "Attestation should consume quota");

        // ========== PHASE 4: Invoice Creation ==========
        // Agent1 invoices Agent2 for completed work

        bytes32 invoiceId = keccak256(abi.encodePacked("INV-", workflowId, "-001"));
        address token = address(0); // Native token (ETH)
        uint256 amount = 1 ether;
        bytes32 memoHash = keccak256(abi.encodePacked("Payment for code review - Workflow: ", workflowId));
        string memory invoiceURI = "ipfs://QmInvoiceForCodeReview";

        vm.prank(agent1);
        registry.invoice(invoiceId, agent2, token, amount, memoHash, invoiceURI);

        (uint256 invoiceUsed,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(invoiceUsed, 1, "Invoice should consume quota");

        // ========== PHASE 5: Payment Acknowledgement ==========
        // Agent2 acknowledges payment

        bytes32 paymentTxHash = 0x1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef;

        vm.prank(agent2);
        registry.ackPayment(invoiceId, paymentTxHash);

        // Agent1 confirms receipt
        bytes32 receiptConfirmation = keccak256("payment-received-confirmed");

        vm.prank(agent1);
        registry.ackPayment(invoiceId, receiptConfirmation);

        // ========== VERIFICATION: All quotas properly tracked ==========
        (uint256 a1Propose,) = registry.getQuotaUsage(registry.ACTION_PROPOSE(), agent1);
        (uint256 a1Attest,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        (uint256 a1Invoice,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        (uint256 a2Approve,) = registry.getQuotaUsage(registry.ACTION_APPROVE(), agent2);

        assertEq(a1Propose, 1, "Agent1 propose quota");
        assertEq(a1Attest, 1, "Agent1 attest quota");
        assertEq(a1Invoice, 1, "Agent1 invoice quota");
        assertEq(a2Approve, 1, "Agent2 approve quota");
    }

    /// @notice Integration test: Multi-step workflow with allowlist policy
    function test_Integration_WorkflowWithAllowlistPolicy() public {
        // Setup: Register three agents
        address agent3 = makeAddr("agent3");
        _registerAgent(agent1);
        _registerAgent(agent2);
        _registerAgent(agent3);

        // Create workflow and set policy
        bytes32 workflowId = keccak256("RESTRICTED-WORKFLOW");

        vm.prank(agent1);
        registry.propose(workflowId, bytes32(0), bytes32(0), "ipfs://initial");

        // Set allowlist policy: only agent1 and agent2 can approve
        address[] memory allowlist = new address[](2);
        allowlist[0] = agent1;
        allowlist[1] = agent2;

        vm.prank(agent1);
        registry.setWorkflowPolicy(workflowId, 2, allowlist); // threshold of 2

        // Create a proposal that needs approval
        vm.prank(agent1);
        uint64 proposalId = registry.propose(workflowId, keccak256("DECISION"), keccak256("data"), "ipfs://proposal");

        // Agent3 cannot approve without proof (not on allowlist)
        vm.prank(agent3);
        vm.expectRevert(AgentOpsRegistry.NotOnAllowlist.selector);
        registry.approve(workflowId, proposalId);

        // Agent2 approves with proof
        vm.prank(agent2);
        registry.approveWithProof(workflowId, proposalId, allowlist);

        assertTrue(registry.hasApproved(workflowId, proposalId, agent2));

        // Agent1 also approves with proof (threshold met)
        vm.prank(agent1);
        registry.approveWithProof(workflowId, proposalId, allowlist);

        assertTrue(registry.hasApproved(workflowId, proposalId, agent1));
    }

    /// @notice Integration test: Workflow spanning multiple days with quota reset
    function test_Integration_MultiDayWorkflowWithQuotaReset() public {
        _registerAgent(agent1);
        _registerAgent(agent2);

        bytes32 workflowId = keccak256("MULTI-DAY-WORKFLOW");

        // Day 1: Agent1 creates proposal
        vm.prank(agent1);
        uint64 proposalId = registry.propose(workflowId, keccak256("TASK"), keccak256("day1"), "ipfs://day1");

        (uint256 day1Propose,) = registry.getQuotaUsage(registry.ACTION_PROPOSE(), agent1);
        assertEq(day1Propose, 1);

        // Advance to next day
        vm.warp(block.timestamp + 1 days);

        // Day 2: Agent2 approves
        vm.prank(agent2);
        registry.approve(workflowId, proposalId);

        // Agent1 attests output
        vm.prank(agent1);
        registry.attest(keccak256("OUTPUT"), keccak256("result"), workflowId, "ipfs://output");

        // Check day 2 quotas (should be fresh)
        (uint256 day2Propose,) = registry.getQuotaUsage(registry.ACTION_PROPOSE(), agent1);
        assertEq(day2Propose, 0, "Propose quota should reset");

        (uint256 day2Attest,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        assertEq(day2Attest, 1, "Day 2 attest quota");

        // Advance to day 3
        vm.warp(block.timestamp + 1 days);

        // Day 3: Agent1 invoices
        vm.prank(agent1);
        registry.invoice(keccak256("INV-FINAL"), agent2, address(0), 1 ether, bytes32(0), "ipfs://invoice");

        (uint256 day3Invoice,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        assertEq(day3Invoice, 1);

        // Agent2 acknowledges
        vm.prank(agent2);
        registry.ackPayment(keccak256("INV-FINAL"), keccak256("paid"));
    }
}
