// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console} from "forge-std/Script.sol";
import {AgentOpsRegistry} from "../src/AgentOpsRegistry.sol";

/// @title Demo Script for AgentOps Registry
/// @notice End-to-end demonstration of the full AgentOps workflow
/// @dev Shows: registration -> proposal -> approval -> attestation -> invoice -> payment ack
contract Demo is Script {
    // ============ Configuration ============

    // Private keys for demo (DO NOT use in production)
    uint256 constant AUTHORIZER_KEY = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
    uint256 constant AGENT1_KEY = 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d;
    uint256 constant AGENT2_KEY = 0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a;

    // Derived addresses
    address authorizer;
    address agent1;
    address agent2;

    // Contract instance
    AgentOpsRegistry registry;

    // Explorer base URL (configurable via env)
    string explorerBaseUrl;

    function setUp() public {
        // Derive addresses from private keys
        authorizer = vm.addr(AUTHORIZER_KEY);
        agent1 = vm.addr(AGENT1_KEY);
        agent2 = vm.addr(AGENT2_KEY);

        // Get explorer URL from env or use default
        explorerBaseUrl = vm.envOr("EXPLORER_BASE_URL", string("https://explorer.example.com"));
    }

    function run() public {
        console.log("========================================");
        console.log("  AgentOps Registry End-to-End Demo");
        console.log("========================================");
        console.log("");

        // Deploy or use existing contract
        address existingRegistry = vm.envOr("REGISTRY_ADDRESS", address(0));

        if (existingRegistry != address(0)) {
            registry = AgentOpsRegistry(existingRegistry);
            console.log("[Config] Using existing registry:", existingRegistry);
        } else {
            console.log("[Deploy] Deploying new registry...");
            vm.broadcast(AUTHORIZER_KEY);
            registry = new AgentOpsRegistry(authorizer);
            console.log("[Deploy] Registry deployed at:", address(registry));
        }

        console.log("[Config] Authorizer:", authorizer);
        console.log("[Config] Agent1:", agent1);
        console.log("[Config] Agent2:", agent2);
        console.log("");

        // Execute the full workflow
        _phase1_RegisterAgents();
        _phase2_ProposeWorkflow();
        _phase3_ApproveWorkflow();
        _phase4_AttestOutput();
        _phase5_CreateInvoice();
        _phase6_AcknowledgePayment();
        _phase7_VerifyAndSummarize();
    }

    // ============ Phase 1: Agent Registration ============

    function _phase1_RegisterAgents() internal {
        console.log("========================================");
        console.log("  Phase 1: Agent Registration");
        console.log("========================================");

        // Register Agent1 (Worker Agent)
        {
            bytes32 agentIdHash = keccak256("demo-worker-agent-001");
            string memory metadataURI = "ipfs://QmWorkerAgentMetadata";
            uint64 expiresAt = uint64(block.timestamp + 1 hours);
            bytes32 nonce = keccak256(abi.encodePacked("demo-nonce-agent1", block.timestamp));

            bytes memory signature = _createRegistrationSignature(agent1, agentIdHash, metadataURI, expiresAt, nonce);

            vm.broadcast(AGENT1_KEY);
            registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);

            console.log("[Agent1] Registered successfully");
            console.log("  - Address:", agent1);
            console.log("  - Metadata:", metadataURI);
            _logExplorerLink("Registration TX");
        }

        // Register Agent2 (Client Agent)
        {
            bytes32 agentIdHash = keccak256("demo-client-agent-002");
            string memory metadataURI = "ipfs://QmClientAgentMetadata";
            uint64 expiresAt = uint64(block.timestamp + 1 hours);
            bytes32 nonce = keccak256(abi.encodePacked("demo-nonce-agent2", block.timestamp));

            bytes memory signature = _createRegistrationSignature(agent2, agentIdHash, metadataURI, expiresAt, nonce);

            vm.broadcast(AGENT2_KEY);
            registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);

            console.log("[Agent2] Registered successfully");
            console.log("  - Address:", agent2);
            console.log("  - Metadata:", metadataURI);
            _logExplorerLink("Registration TX");
        }

        console.log("");
    }

    // ============ Phase 2: Workflow Proposal ============

    bytes32 workflowId;
    uint64 proposalId;

    function _phase2_ProposeWorkflow() internal {
        console.log("========================================");
        console.log("  Phase 2: Workflow Proposal");
        console.log("========================================");

        workflowId = keccak256("DEMO-WORKFLOW-CODE-REVIEW-001");
        bytes32 proposalKind = keccak256("CODE_REVIEW_REQUEST");
        bytes32 proposalDigest = keccak256(
            "Perform security audit and code review for smart contract repository. "
            "Deliverables: vulnerability report, code quality assessment, recommendations."
        );
        string memory proposalURI = "ipfs://QmProposalDetails";

        vm.broadcast(AGENT1_KEY);
        proposalId = registry.propose(workflowId, proposalKind, proposalDigest, proposalURI);

        console.log("[Agent1] Created workflow proposal");
        console.log("  - Workflow ID:", vm.toString(workflowId));
        console.log("  - Proposal ID:", proposalId);
        console.log("  - Kind: CODE_REVIEW_REQUEST");
        console.log("  - Details URI:", proposalURI);
        _logExplorerLink("Proposal TX");
        console.log("");
    }

    // ============ Phase 3: Workflow Approval ============

    function _phase3_ApproveWorkflow() internal {
        console.log("========================================");
        console.log("  Phase 3: Workflow Approval");
        console.log("========================================");

        vm.broadcast(AGENT2_KEY);
        registry.approve(workflowId, proposalId);

        console.log("[Agent2] Approved the proposal");
        console.log("  - Workflow ID:", vm.toString(workflowId));
        console.log("  - Proposal ID:", proposalId);
        console.log("  - Approval Status: APPROVED");
        _logExplorerLink("Approval TX");
        console.log("");
    }

    // ============ Phase 4: Work Attestation ============

    bytes32 contextId;

    function _phase4_AttestOutput() internal {
        console.log("========================================");
        console.log("  Phase 4: Output Attestation");
        console.log("========================================");

        bytes32 attestKind = keccak256("DELIVERABLE");
        bytes32 outputDigest = keccak256(
            abi.encodePacked(
                "Security audit complete. Findings: ",
                "- 2 critical vulnerabilities identified and documented. ",
                "- 5 medium-severity issues noted. ",
                "- Code quality score: 8.5/10. ",
                "- Full report available at attached URI."
            )
        );
        contextId = keccak256(abi.encodePacked(workflowId, proposalId));
        string memory outputURI = "ipfs://QmSecurityAuditReport";

        vm.broadcast(AGENT1_KEY);
        registry.attest(attestKind, outputDigest, contextId, outputURI);

        console.log("[Agent1] Attested work output");
        console.log("  - Kind: DELIVERABLE");
        console.log("  - Context (workflow+proposal):", vm.toString(contextId));
        console.log("  - Output URI:", outputURI);
        _logExplorerLink("Attestation TX");
        console.log("");
    }

    // ============ Phase 5: Invoice Creation ============

    bytes32 invoiceId;

    function _phase5_CreateInvoice() internal {
        console.log("========================================");
        console.log("  Phase 5: Invoice Creation");
        console.log("========================================");

        invoiceId = keccak256(abi.encodePacked("INV-", workflowId, "-001"));
        address token = address(0); // Native token (ETH)
        uint256 amount = 0.5 ether;
        bytes32 memoHash =
            keccak256(abi.encodePacked("Payment for code review and security audit services - ", workflowId));
        string memory invoiceURI = "ipfs://QmInvoiceDetails";

        vm.broadcast(AGENT1_KEY);
        registry.invoice(invoiceId, agent2, token, amount, memoHash, invoiceURI);

        console.log("[Agent1] Created invoice for Agent2");
        console.log("  - Invoice ID:", vm.toString(invoiceId));
        console.log("  - Payer:", agent2);
        console.log("  - Token: Native (ETH)");
        console.log("  - Amount: 0.5 ETH");
        console.log("  - Details URI:", invoiceURI);
        _logExplorerLink("Invoice TX");
        console.log("");
    }

    // ============ Phase 6: Payment Acknowledgement ============

    function _phase6_AcknowledgePayment() internal {
        console.log("========================================");
        console.log("  Phase 6: Payment Acknowledgement");
        console.log("========================================");

        // Simulate a payment transaction hash
        bytes32 paymentRef = 0xabcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890;

        vm.broadcast(AGENT2_KEY);
        registry.ackPayment(invoiceId, paymentRef);

        console.log("[Agent2] Acknowledged payment");
        console.log("  - Invoice ID:", vm.toString(invoiceId));
        console.log("  - Payment Reference:", vm.toString(paymentRef));
        _logExplorerLink("Payment Ack TX");
        console.log("");
    }

    // ============ Phase 7: Verification & Summary ============

    function _phase7_VerifyAndSummarize() internal {
        console.log("========================================");
        console.log("  Phase 7: Verification & Summary");
        console.log("========================================");

        // Verify registrations
        bool agent1Registered = registry.isRegistered(agent1);
        bool agent2Registered = registry.isRegistered(agent2);

        console.log("[Verification] Registration Status:");
        console.log("  - Agent1 registered:", agent1Registered);
        console.log("  - Agent2 registered:", agent2Registered);

        // Verify approval
        bool approved = registry.hasApproved(workflowId, proposalId, agent2);
        console.log("[Verification] Approval Status:");
        console.log("  - Agent2 approved proposal:", approved);

        // Check quotas used
        (uint256 agent1Propose,) = registry.getQuotaUsage(registry.ACTION_PROPOSE(), agent1);
        (uint256 agent1Attest,) = registry.getQuotaUsage(registry.ACTION_ATTEST(), agent1);
        (uint256 agent1Invoice,) = registry.getQuotaUsage(registry.ACTION_INVOICE(), agent1);
        (uint256 agent2Approve,) = registry.getQuotaUsage(registry.ACTION_APPROVE(), agent2);

        console.log("[Verification] Quota Usage (today):");
        console.log("  - Agent1 proposals:", agent1Propose);
        console.log("  - Agent1 attestations:", agent1Attest);
        console.log("  - Agent1 invoices:", agent1Invoice);
        console.log("  - Agent2 approvals:", agent2Approve);

        // Workflow creator check
        address creator = registry.workflowCreators(workflowId);
        console.log("[Verification] Workflow Creator:");
        console.log("  - Creator address:", creator);
        console.log("  - Matches Agent1:", creator == agent1);

        console.log("");
        console.log("========================================");
        console.log("  DEMO COMPLETE - All Events Indexed");
        console.log("========================================");
        console.log("");
        console.log("Events emitted (indexable via logs):");
        console.log("  1. AgentRegistered (x2)");
        console.log("  2. Proposed");
        console.log("  3. Approved");
        console.log("  4. Attested");
        console.log("  5. Invoiced");
        console.log("  6. PaymentAcknowledged");
        console.log("");
        console.log("Registry Address:", address(registry));
        console.log("Explorer:", explorerBaseUrl);
    }

    // ============ Helper Functions ============

    function _createRegistrationSignature(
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
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(AUTHORIZER_KEY, ethSignedMessageHash);
        return abi.encodePacked(r, s, v);
    }

    function _toEthSignedMessageHash(bytes32 hash) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", hash));
    }

    function _logExplorerLink(string memory txType) internal view {
        // Note: In a real script, you'd capture the tx hash from the broadcast
        // For demo purposes, we just show the pattern
        console.log("  - Explorer:", string.concat(explorerBaseUrl, "/tx/<tx_hash>"));
        console.log("  - Type:", txType);
    }
}
