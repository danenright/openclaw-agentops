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
            abi.encodePacked(
                block.chainid, address(registry), agent, _agentIdHash, metadataURIHash, _expiresAt, _nonce
            )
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
        uint256 currentTimestamp = 1704067200; // Jan 1, 2024 00:00:00 UTC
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
}
