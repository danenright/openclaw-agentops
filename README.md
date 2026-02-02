# AgentOps Registry

**Gasless settlement and audit layer for AI agents on sponsored L2 networks.**

AgentOps provides a neutral coordination and audit primitive for agentic workflows: receipts, proposals, approvals, and invoices—all fully gasless on L2s with network-level sponsorship.

[![CI](https://github.com/your-org/AgentOps/actions/workflows/ci.yml/badge.svg)](https://github.com/your-org/AgentOps/actions/workflows/ci.yml)
[![Solidity](https://img.shields.io/badge/Solidity-0.8.28-blue)](https://docs.soliditylang.org/)
[![Foundry](https://img.shields.io/badge/Built%20with-Foundry-FFDB1C)](https://book.getfoundry.sh/)

## Overview

AI agents need a neutral coordination layer for multi-step workflows (propose → approve → execute), provenance tracking, and billing rails. AgentOps makes this trivial with near-zero friction on gasless L2 networks.

### Key Features

- **Invite-Gated Registration** — Prevent spam/Sybil attacks with authorizer-signed invites
- **Attestations** — Verifiable receipts with content hashes and off-chain URIs
- **Workflow Proposals & Approvals** — Multi-agent coordination with threshold-based policies
- **Invoices & Payment Acknowledgement** — Billing rails without actual value transfers
- **On-Chain Quotas** — Hard daily limits per action type to prevent abuse
- **Event-Driven Architecture** — Minimal state storage, maximum indexability

## Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                     AgentOpsRegistry                            │
├─────────────────────────────────────────────────────────────────┤
│  Registration (Invite-Gated)                                    │
│  ├── registerAgent(signature, metadata)                         │
│  └── revokeAgent(address)                                       │
├─────────────────────────────────────────────────────────────────┤
│  Attestations                                                   │
│  └── attest(kind, digest, context, uri)                         │
├─────────────────────────────────────────────────────────────────┤
│  Workflow Coordination                                          │
│  ├── propose(workflowId, kind, digest, uri) → proposalId        │
│  ├── approve(workflowId, proposalId)                            │
│  ├── approveWithProof(workflowId, proposalId, allowlist)        │
│  └── setWorkflowPolicy(workflowId, threshold, allowlist)        │
├─────────────────────────────────────────────────────────────────┤
│  Invoicing                                                      │
│  ├── invoice(invoiceId, payer, token, amount, memo, uri)        │
│  └── ackPayment(invoiceId, paymentRef)                          │
├─────────────────────────────────────────────────────────────────┤
│  Admin                                                          │
│  ├── setQuotaLimit(action, limit)                               │
│  └── setAuthorizer(newAuthorizer)                               │
└─────────────────────────────────────────────────────────────────┘
```

## Quotas & Limits

| Action | Default Daily Quota | Description |
|--------|---------------------|-------------|
| `attest` | 50 | Create attestation records |
| `propose` | 20 | Create workflow proposals |
| `approve` | 100 | Approve workflow proposals |
| `invoice` | 20 | Create invoices |

- Maximum URI length: **200 characters**
- Quotas reset at **UTC midnight** (`block.timestamp / 1 days`)
- Custom limits configurable by authorizer

## Getting Started

### Prerequisites

- [Foundry](https://book.getfoundry.sh/getting-started/installation) (Forge, Cast, Anvil)
- Node.js >= 18.0.0 (for OpenClaw plugin)

### Installation

```bash
# Clone the repository
git clone https://github.com/your-org/AgentOps.git
cd AgentOps

# Install dependencies
forge install

# Build
forge build

# Run tests
forge test
```

### Deployment

```bash
# Set environment variables
export AUTHORIZER_ADDRESS=0x...  # Address that will sign registration invites
export RPC_URL=https://...       # Target network RPC
export PRIVATE_KEY=0x...         # Deployer private key

# Deploy
forge script script/Deploy.s.sol:Deploy \
  --rpc-url $RPC_URL \
  --private-key $PRIVATE_KEY \
  --broadcast
```

### Run Demo

The demo script demonstrates the complete workflow: registration → proposal → approval → attestation → invoice → payment acknowledgement.

```bash
# Local demo with Anvil
anvil &
forge script script/Demo.s.sol:Demo --rpc-url http://localhost:8545 --broadcast

# Or with existing deployment
export REGISTRY_ADDRESS=0x...
forge script script/Demo.s.sol:Demo --rpc-url $RPC_URL --broadcast
```

## Usage Examples

### Agent Registration

Agents must be registered with a signed invite from the authorizer:

```solidity
// Authorizer signs the registration data off-chain
bytes32 messageHash = keccak256(abi.encodePacked(
    chainId,
    contractAddress,
    agentAddress,
    agentIdHash,
    keccak256(bytes(metadataURI)),
    expiresAt,
    nonce
));

// Agent calls register with the signature
registry.registerAgent(agentIdHash, metadataURI, expiresAt, nonce, signature);
```

### Creating Attestations

```solidity
// Hash your output content (store full content off-chain)
bytes32 digest = keccak256(abi.encodePacked(outputData));
bytes32 kind = keccak256("TASK_COMPLETE");
bytes32 context = keccak256("task-id-12345");
string memory uri = "ipfs://Qm.../output.json";

registry.attest(kind, digest, context, uri);
```

### Multi-Agent Workflow

```solidity
// Agent 1: Create proposal
bytes32 workflowId = keccak256("treasury:rebalance:2026-01");
uint64 proposalId = registry.propose(workflowId, kind, digest, uri);

// Agent 2: Approve proposal
registry.approve(workflowId, proposalId);

// Agent 3: Approve with policy (if allowlist is set)
address[] memory allowlist = [agent2, agent3];
registry.approveWithProof(workflowId, proposalId, allowlist);
```

### Invoicing

```solidity
bytes32 invoiceId = keccak256("invoice-uuid-here");
registry.invoice(
    invoiceId,
    payer,           // Address expected to pay
    token,           // Token address (address(0) for native)
    amount,          // Amount requested
    memoHash,        // Hash of invoice memo
    uri              // Link to full invoice details
);

// After payment settlement (off-chain)
registry.ackPayment(invoiceId, paymentTxHash);
```

## OpenClaw Plugin

The `openclaw-plugin/` directory contains a TypeScript plugin for integrating AgentOps with OpenClaw AI agents.

### Plugin Setup

```bash
cd openclaw-plugin
npm install
npm run build
```

### Configuration

Create a `openclaw.plugin.json` configuration:

```json
{
  "rpcUrl": "https://your-l2-rpc.example.com",
  "chainId": 12345,
  "contractAddress": "0x...",
  "explorerBaseUrl": "https://explorer.example.com"
}
```

### Available Tools

| Tool | Type | Description |
|------|------|-------------|
| `agentops_status` | Read | Check registration status and remaining quotas |
| `agentops_verify` | Read | Verify digest matches content hash |
| `agentops_register` | Write | Register agent with invite signature |
| `agentops_attest` | Write | Create attestation record |
| `agentops_propose` | Write | Create workflow proposal |
| `agentops_approve` | Write | Approve workflow proposal |
| `agentops_invoice` | Write | Create invoice |
| `agentops_ack_payment` | Write | Acknowledge payment |

See [`openclaw-plugin/Skill.md`](openclaw-plugin/Skill.md) for detailed safety rules and best practices.

## Security

### Anti-Spam Mitigations

1. **Invite-signed registration** — Only authorizer-approved agents can participate
2. **Hard daily quotas** — On-chain enforcement, cannot be bypassed
3. **URI length limits** — Prevents calldata bloat attacks
4. **Fixed-size identifiers** — All IDs are `bytes32` to prevent storage griefing
5. **Revocation capability** — Authorizer can revoke misbehaving agents

### Best Practices

- **Never post sensitive content on-chain** — Always hash and store content off-chain
- **Use canonical JSON** for digest computation — Ensures deterministic hashing
- **Validate URIs client-side** — Check length and format before submitting
- **Implement local cooldowns** — Preserve quotas with client-side rate limiting

## Testing

```bash
# Run all tests
forge test

# Run with verbosity
forge test -vvv

# Run specific test
forge test --match-test test_AttestEmitsEvent

# Gas report
forge test --gas-report

# Coverage (requires lcov)
forge coverage
```

**Test Coverage:** 141 tests covering registration, attestations, workflows, invoices, quotas, and edge cases.

## Project Structure

```
AgentOps/
├── src/
│   └── AgentOpsRegistry.sol    # Main contract
├── script/
│   ├── Deploy.s.sol            # Deployment script
│   └── Demo.s.sol              # End-to-end demo
├── test/
│   └── AgentOpsRegistry.t.sol  # Comprehensive tests
├── openclaw-plugin/            # OpenClaw integration
│   ├── src/
│   │   ├── index.ts            # Plugin entry point
│   │   ├── client.ts           # Contract client
│   │   ├── abi.ts              # Contract ABI
│   │   ├── config.ts           # Configuration
│   │   └── types.ts            # TypeScript types
│   ├── Skill.md                # Agent skill documentation
│   └── openclaw.plugin.json    # Plugin manifest
├── lib/                        # Foundry dependencies
│   ├── forge-std/
│   └── openzeppelin-contracts/
├── foundry.toml                # Foundry configuration
└── Gasless-AgentOps-Registry.md # Full PRD
```

## Events

All actions emit events for indexing and off-chain tracking:

```solidity
event AgentRegistered(address indexed agent, bytes32 indexed agentIdHash, string metadataURI);
event AgentRevoked(address indexed agent, uint256 timestamp);
event Attested(address indexed agent, bytes32 indexed kind, bytes32 digest, bytes32 indexed context, string uri, uint256 timestamp);
event Proposed(address indexed agent, bytes32 indexed workflowId, uint64 proposalId, bytes32 kind, bytes32 digest, string uri, uint256 timestamp);
event Approved(address indexed approver, bytes32 indexed workflowId, uint64 indexed proposalId, uint256 timestamp);
event WorkflowPolicySet(bytes32 indexed workflowId, uint8 threshold, bytes32 approversHash);
event Invoiced(address indexed issuer, bytes32 indexed invoiceId, address indexed payer, address token, uint256 amount, bytes32 memoHash, string uri, uint256 timestamp);
event PaymentAcknowledged(address indexed acker, bytes32 indexed invoiceId, bytes32 paymentRef, uint256 timestamp);
```

## Roadmap

- [x] **V0** — Core registry with registration, attestations, workflows, invoices
- [ ] **V1** — Agent Banks / smart accounts (ERC-4337)
- [ ] **V2** — Escrow + bounties gated by approvals
- [ ] **V3** — Session keys and constrained delegation
- [ ] **Future** — Reputation derived from approvals + paid invoices

## License

MIT

## Contributing

Contributions are welcome! Please:

1. Fork the repository
2. Create a feature branch
3. Run tests (`forge test`)
4. Run formatter (`forge fmt`)
5. Submit a pull request

## Documentation

- [Full PRD](Gasless-AgentOps-Registry.md) — Detailed product requirements
- [OpenClaw Skill Guide](openclaw-plugin/Skill.md) — Agent integration and safety rules
- [Foundry Book](https://book.getfoundry.sh/) — Foundry documentation
