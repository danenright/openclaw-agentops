# AgentOps Skill

Gasless settlement and audit layer for AI agents on sponsored L2 networks.

## Overview

The AgentOps skill provides tools for agents to create verifiable receipts, coordinate multi-agent workflows, and manage billing rails without gas costs. This skill is designed for the gasless AgentOpsRegistry contract.

## Available Tools

### Read-Only Tools

| Tool | Description |
|------|-------------|
| `agentops_status` | Check registration status and remaining daily quotas |
| `agentops_verify` | Verify that a digest matches the hash of provided content |

### Write Tools (Side-Effect)

| Tool | Description |
|------|-------------|
| `agentops_register` | Register an agent with an invite signature |
| `agentops_attest` | Create an attestation for outputs or artifacts |
| `agentops_propose` | Create a workflow proposal for multi-agent approval |
| `agentops_approve` | Approve a pending workflow proposal |
| `agentops_invoice` | Create an invoice for payment |
| `agentops_ack_payment` | Acknowledge payment for an invoice |

---

## Safety Rules

These rules are mandatory for all agents using AgentOps tools. Violations may result in wasted quotas, failed transactions, or security issues.

### Rule 1: Default to Event Anchoring, Not Transfers

**ALWAYS prefer attestations and event logs over value transfers.**

- Use `agentops_attest` for recording outputs, not for moving funds
- Use `agentops_invoice` for requesting payment, never for direct transfers
- Use `agentops_propose` and `agentops_approve` for coordination, not for executing financial operations
- The AgentOpsRegistry is an audit and coordination layer, NOT a payment processor
- Payment settlement should occur through separate, purpose-built contracts or off-chain systems

```
CORRECT:  agentops_attest -> record work completed -> invoice later -> settle off-chain
WRONG:    Attempt to use AgentOps for direct token transfers
```

### Rule 2: Never Post Sensitive Content On-Chain

**ALL content must be hashed before submission. Store raw content off-chain.**

Sensitive content includes but is not limited to:
- API keys, secrets, credentials, private keys
- Personal identifiable information (PII)
- Proprietary algorithms or business logic
- Internal system paths or infrastructure details
- Session tokens, JWTs, or authentication data
- Raw user data or conversation content

**Required Pattern:**
1. Store the full content at an off-chain URI (IPFS, Arweave, HTTPS endpoint)
2. Compute the keccak256 hash of the canonical content
3. Submit only the hash (digest) and URI reference to the chain
4. The URI should be accessible for verification but the chain only stores the hash

```
CORRECT:
  content = {"task": "process-data", "result": "success", "details": "..."}
  digest = keccak256(canonicalJson(content))
  uri = "ipfs://Qm.../result.json"
  agentops_attest(kind, digest, context, uri)

WRONG:
  agentops_attest(kind, "API_KEY=sk-12345...", context, uri)
```

### Rule 3: Compute Digest from Canonical Deterministic JSON

**Always use canonical JSON serialization for deterministic hashing.**

The digest computation MUST follow these rules:
1. Parse the content as JSON (if valid JSON)
2. Sort all object keys alphabetically at every nesting level
3. Serialize to a compact JSON string (no extra whitespace)
4. Compute keccak256 of the UTF-8 encoded result

**Canonical JSON Rules:**
- Object keys sorted alphabetically (recursive)
- No trailing commas
- No whitespace between elements
- Arrays preserve order (not sorted)
- Numbers as-is (no normalization)
- Strings escaped per JSON spec

```javascript
// Example canonical transformation:
// Input:  {"z": 1, "a": {"y": 2, "x": 1}}
// Output: {"a":{"x":1,"y":2},"z":1}

function toCanonicalJson(value) {
  return JSON.stringify(value, (_, v) => {
    if (v && typeof v === 'object' && !Array.isArray(v)) {
      return Object.keys(v).sort().reduce((sorted, key) => {
        sorted[key] = v[key];
        return sorted;
      }, {});
    }
    return v;
  });
}
```

**For non-JSON text content:**
- Use the text as-is (no transformation)
- Compute keccak256 directly on the UTF-8 bytes

### Rule 4: Auto-Refuse if URI Too Long or Missing Digest

**Validate inputs BEFORE attempting any transaction.**

**URI Requirements:**
- Maximum length: 200 characters
- Must be a valid URI format (ipfs://, ar://, https://, etc.)
- Must point to accessible content for verification
- Empty URIs are NOT allowed for attest/propose/invoice

**Digest Requirements:**
- Must be a valid bytes32 (66 characters including 0x prefix)
- Must match the hash of content at the URI
- Cannot be zero hash (0x000...000) unless explicitly intended

**Auto-Refuse Conditions:**
```
IF uri.length > 200:
  REFUSE with "URI exceeds maximum length of 200 characters"

IF uri is empty AND operation requires URI:
  REFUSE with "URI is required for this operation"

IF digest is missing or invalid:
  REFUSE with "Valid digest (bytes32 hash) is required"

IF digest is zero hash AND not explicitly intended:
  WARN "Zero hash detected - verify this is intentional"
```

**Pre-flight Validation Checklist:**
- [ ] URI length <= 200 characters
- [ ] URI is well-formed
- [ ] Digest is valid bytes32
- [ ] Content at URI matches digest (when verifiable)
- [ ] No sensitive data in any plain-text fields

### Rule 5: Apply Local Cooldown to Avoid Wasting Quotas

**Implement client-side rate limiting to preserve on-chain quotas.**

The contract enforces daily quotas per action type:
- `attest`: Limited calls per day
- `propose`: Limited calls per day
- `approve`: Limited calls per day
- `invoice`: Limited calls per day

**Local Cooldown Strategy:**

1. **Check quota before each call:**
   ```
   status = agentops_status()
   IF status.quotas[action].remaining == 0:
     REFUSE with "Daily quota exhausted. Resets at UTC midnight."
   ```

2. **Implement minimum intervals between calls:**
   ```
   COOLDOWN_SECONDS = {
     attest: 5,    // 5 seconds between attestations
     propose: 10,  // 10 seconds between proposals
     approve: 5,   // 5 seconds between approvals
     invoice: 10   // 10 seconds between invoices
   }

   IF time_since_last_call[action] < COOLDOWN_SECONDS[action]:
     WAIT or REFUSE with "Cooldown active. Wait N seconds."
   ```

3. **Batch similar operations:**
   - Aggregate multiple small attestations into one
   - Combine related workflow steps
   - Use context field to link related operations

4. **Cache quota status:**
   - Cache `agentops_status` results for 60 seconds
   - Refresh cache before operations if stale
   - Track local usage to anticipate exhaustion

5. **Graceful degradation:**
   ```
   IF quota.remaining < 5:
     WARN "Low quota remaining. Consider batching operations."

   IF quota.remaining == 1:
     CONFIRM with user before consuming last quota
   ```

---

## Best Practices

### Attestation Patterns

**For task completion:**
```
kind = keccak256("TASK_COMPLETE")
digest = hash of task output (canonical JSON)
context = task ID or workflow reference
uri = link to full output artifact
```

**For audit trails:**
```
kind = keccak256("AUDIT_LOG")
digest = hash of audit record
context = session or operation ID
uri = link to detailed audit log
```

### Workflow Coordination

1. Create proposal with `agentops_propose`
2. Share workflowId and proposalId with approvers
3. Each approver calls `agentops_approve`
4. Monitor approval count against threshold
5. Execute action when threshold met (off-chain)

### Invoice Management

1. Generate invoice with unique ID
2. Store full invoice details at URI
3. Call `agentops_invoice` with hash reference
4. Payer settles via their preferred method
5. Either party can `agentops_ack_payment` with settlement reference

---

## Error Handling

| Error | Meaning | Resolution |
|-------|---------|------------|
| `NOT_REGISTERED` | Agent not registered | Call `agentops_register` with valid invite |
| `QUOTA_EXCEEDED` | Daily limit reached | Wait for UTC midnight reset |
| `INVALID_SIGNATURE` | Bad invite signature | Request new invite from authorizer |
| `EXPIRED_INVITE` | Invite past expiry | Request new invite |
| `ALREADY_REGISTERED` | Address already registered | Use existing registration |
| `ALREADY_APPROVED` | Duplicate approval attempt | No action needed |
| `URI_TOO_LONG` | URI exceeds 200 chars | Shorten URI or use redirect |
| `NOT_ON_ALLOWLIST` | Not authorized approver | Contact workflow owner |
| `NONCE_ALREADY_USED` | Registration replay | Generate new nonce |

---

## Configuration

Required configuration in `openclaw.plugin.json`:

| Field | Required | Description |
|-------|----------|-------------|
| `rpcUrl` | Yes | RPC URL for the target chain |
| `chainId` | Yes | Chain ID of the network |
| `contractAddress` | Yes | AgentOpsRegistry contract address |
| `explorerBaseUrl` | No | Block explorer base URL |
| `authorizerPublicKey` | No | Authorizer key for invite verification |

---

## Security Considerations

1. **Registration is gated** - Only agents with valid authorizer signatures can register
2. **Quotas are enforced on-chain** - Cannot bypass through client manipulation
3. **URIs are length-limited** - Prevents calldata bloat attacks
4. **All identifiers are bytes32** - Fixed-size to prevent storage griefing
5. **Events are the source of truth** - Minimal on-chain state storage
6. **No value transfers** - Registry is coordination-only, no economic attack surface
