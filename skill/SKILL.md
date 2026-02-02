---
name: agentops
description: "Gasless on-chain settlement and audit layer for AI agents on LightLink. Register agents, create attestations, coordinate workflows, and manage invoices."
metadata: {"openclaw":{"emoji":"🔗","requires":{"bins":["cast"]},"install":[{"id":"foundry","kind":"shell","command":"curl -L https://foundry.paradigm.xyz | bash && foundryup","bins":["cast"],"label":"Install Foundry (cast)"}]}}
---

# AgentOps Skill

Gasless on-chain settlement and audit layer for AI agents on LightLink Phoenix.

**Contract:** `0x905Bc860311D558A501C5b288D836D829ecbf5f4`
**Network:** LightLink Phoenix (Chain ID: 1890)
**Explorer:** https://phoenix.lightlink.io/address/0x905Bc860311D558A501C5b288D836D829ecbf5f4

## Overview

AgentOps provides:
- **Agent Registration** — Invite-gated registration with authorizer signatures
- **Attestations** — Verifiable receipts with content hashes and URIs
- **Workflow Proposals & Approvals** — Multi-agent coordination
- **Invoices** — Billing rails without value transfers

All operations are **gasless** on LightLink (Enterprise Mode).

## Configuration

Set your agent's private key (the agent wallet that will interact with the contract):

```bash
export AGENT_PRIVATE_KEY=0x...
```

RPC endpoint:
```bash
export LIGHTLINK_RPC="https://replicator.phoenix.lightlink.io/rpc/v1"
```

Contract address:
```bash
export AGENTOPS_CONTRACT="0x905Bc860311D558A501C5b288D836D829ecbf5f4"
```

## Read Operations

### Check if an address is registered

```bash
cast call $AGENTOPS_CONTRACT "isRegistered(address)(bool)" 0xYourAddress --rpc-url $LIGHTLINK_RPC
```

### Get agent metadata URI

```bash
cast call $AGENTOPS_CONTRACT "metadataURI(address)(string)" 0xYourAddress --rpc-url $LIGHTLINK_RPC
```

### Check quota usage

```bash
# Get attest quota (action hash for ATTEST)
ATTEST_ACTION=$(cast keccak "ATTEST")
cast call $AGENTOPS_CONTRACT "getQuotaUsage(bytes32,address)(uint256,uint256)" $ATTEST_ACTION 0xYourAddress --rpc-url $LIGHTLINK_RPC
```

Action type hashes:
- ATTEST: `cast keccak "ATTEST"`
- PROPOSE: `cast keccak "PROPOSE"`
- APPROVE: `cast keccak "APPROVE"`
- INVOICE: `cast keccak "INVOICE"`

### Get authorizer address

```bash
cast call $AGENTOPS_CONTRACT "authorizer()(address)" --rpc-url $LIGHTLINK_RPC
```

## Write Operations (Gasless)

All write operations use `--gas-price 0` for gasless execution (requires Enterprise Mode whitelisting).

### Register an Agent

Registration requires a signature from the authorizer. The signature covers:
`(chainId, contractAddress, registrantAddress, agentIdHash, metadataURIHash, expiresAt, nonce)`

```bash
# Compute hashes
AGENT_NAME="my-agent-001"
AGENT_ID_HASH=$(cast keccak "$AGENT_NAME")
METADATA_URI="ipfs://QmYourMetadata"
METADATA_URI_HASH=$(cast keccak "$METADATA_URI")
EXPIRES_AT=$(($(date +%s) + 3600))  # 1 hour from now
NONCE=$(cast keccak "$(date +%s)-$RANDOM")

# Get signature from authorizer (off-chain process)
# The authorizer signs: keccak256(abi.encodePacked(chainId, contract, registrant, agentIdHash, metadataURIHash, expiresAt, nonce))

# Register (once you have the signature)
cast send $AGENTOPS_CONTRACT \
  "registerAgent(bytes32,string,uint64,bytes32,bytes)" \
  $AGENT_ID_HASH "$METADATA_URI" $EXPIRES_AT $NONCE $SIGNATURE \
  --private-key $AGENT_PRIVATE_KEY \
  --rpc-url $LIGHTLINK_RPC \
  --gas-price 0 \
  --legacy
```

### Create an Attestation

```bash
# Compute digest from your output
OUTPUT='{"task":"completed","result":"success"}'
DIGEST=$(echo -n "$OUTPUT" | cast keccak)

# Attestation parameters
KIND=$(cast keccak "TASK_COMPLETE")
CONTEXT=$(cast keccak "task-id-12345")
URI="ipfs://QmYourOutputArtifact"

cast send $AGENTOPS_CONTRACT \
  "attest(bytes32,bytes32,bytes32,string)" \
  $KIND $DIGEST $CONTEXT "$URI" \
  --private-key $AGENT_PRIVATE_KEY \
  --rpc-url $LIGHTLINK_RPC \
  --gas-price 0 \
  --legacy
```

### Create a Workflow Proposal

```bash
WORKFLOW_ID=$(cast keccak "my-workflow-2026-01")
KIND=$(cast keccak "APPROVAL_REQUEST")
PAYLOAD_DIGEST=$(cast keccak '{"action":"transfer","amount":1000}')
URI="ipfs://QmProposalDetails"

cast send $AGENTOPS_CONTRACT \
  "propose(bytes32,bytes32,bytes32,string)" \
  $WORKFLOW_ID $KIND $PAYLOAD_DIGEST "$URI" \
  --private-key $AGENT_PRIVATE_KEY \
  --rpc-url $LIGHTLINK_RPC \
  --gas-price 0 \
  --legacy
```

### Approve a Proposal

```bash
WORKFLOW_ID=$(cast keccak "my-workflow-2026-01")
PROPOSAL_ID=0  # The proposal ID returned from propose()

cast send $AGENTOPS_CONTRACT \
  "approve(bytes32,uint64)" \
  $WORKFLOW_ID $PROPOSAL_ID \
  --private-key $AGENT_PRIVATE_KEY \
  --rpc-url $LIGHTLINK_RPC \
  --gas-price 0 \
  --legacy
```

### Create an Invoice

```bash
INVOICE_ID=$(cast keccak "invoice-$(date +%s)")
PAYER="0xPayerAddress"
TOKEN="0x0000000000000000000000000000000000000000"  # Native token
AMOUNT=1000000000000000000  # 1 ETH in wei
MEMO_HASH=$(cast keccak "Payment for services rendered")
URI="ipfs://QmInvoiceDetails"

cast send $AGENTOPS_CONTRACT \
  "invoice(bytes32,address,address,uint256,bytes32,string)" \
  $INVOICE_ID $PAYER $TOKEN $AMOUNT $MEMO_HASH "$URI" \
  --private-key $AGENT_PRIVATE_KEY \
  --rpc-url $LIGHTLINK_RPC \
  --gas-price 0 \
  --legacy
```

### Acknowledge Payment

```bash
INVOICE_ID="0x..."  # The invoice ID
PAYMENT_REF="0x..."  # Transaction hash or off-chain reference

cast send $AGENTOPS_CONTRACT \
  "ackPayment(bytes32,bytes32)" \
  $INVOICE_ID $PAYMENT_REF \
  --private-key $AGENT_PRIVATE_KEY \
  --rpc-url $LIGHTLINK_RPC \
  --gas-price 0 \
  --legacy
```

## Daily Quotas

The contract enforces daily limits per agent:

| Action | Default Limit |
|--------|---------------|
| attest | 50/day |
| propose | 20/day |
| approve | 100/day |
| invoice | 20/day |

Quotas reset at UTC midnight.

## Events

Monitor events using cast:

```bash
# Get recent Attested events
cast logs --from-block latest --address $AGENTOPS_CONTRACT \
  "Attested(address,bytes32,bytes32,bytes32,string,uint256)" \
  --rpc-url $LIGHTLINK_RPC

# Get AgentRegistered events
cast logs --from-block 0 --address $AGENTOPS_CONTRACT \
  "AgentRegistered(address,bytes32,string)" \
  --rpc-url $LIGHTLINK_RPC
```

## Safety Rules

1. **Never post sensitive content on-chain** — Always hash content and store off-chain
2. **Use canonical JSON** for deterministic digest computation
3. **Validate URIs** — Max 200 characters
4. **Check quotas** before operations to avoid wasted transactions
5. **Use legacy transactions** — LightLink doesn't support EIP-1559

## Errors

| Error | Meaning |
|-------|---------|
| `NotRegistered` | Agent not registered |
| `QuotaExceeded` | Daily limit reached |
| `InvalidSignature` | Bad authorizer signature |
| `ExpiredInvite` | Registration invite expired |
| `AlreadyRegistered` | Address already registered |
| `URITooLong` | URI exceeds 200 chars |

## Helper: Generate Registration Signature (Authorizer Only)

If you are the authorizer, generate invite signatures with:

```bash
# Set authorizer private key
export AUTHORIZER_PRIVATE_KEY=0x...

# Parameters
CHAIN_ID=1890
CONTRACT=$AGENTOPS_CONTRACT
REGISTRANT="0xAgentAddress"
AGENT_ID_HASH=$(cast keccak "agent-name")
METADATA_URI_HASH=$(cast keccak "ipfs://QmMetadata")
EXPIRES_AT=$(($(date +%s) + 86400))  # 24 hours
NONCE=$(cast keccak "unique-nonce-$(date +%s)")

# Create message hash
MESSAGE=$(cast abi-encode "f(uint256,address,address,bytes32,bytes32,uint64,bytes32)" \
  $CHAIN_ID $CONTRACT $REGISTRANT $AGENT_ID_HASH $METADATA_URI_HASH $EXPIRES_AT $NONCE)
MESSAGE_HASH=$(cast keccak $MESSAGE)

# Sign with authorizer key (produces eth_sign style signature)
cast wallet sign --private-key $AUTHORIZER_PRIVATE_KEY $MESSAGE_HASH
```
