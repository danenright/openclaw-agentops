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
}
