PRD: Gasless AgentOps Registry + OpenClaw Skill

Product name: AgentOps (Gasless)
Goal: Ship a safe, fully-gasless on-chain workflow primitive that makes your L2 instantly relevant to agentic automation: receipts, proposals, approvals, and invoices—with strong anti-spam because transactions are literally free.

1) Context and problem
Context

Network-level sponsorship makes interactions with whitelisted contracts fully free (gas price 0).

This is a powerful differentiator, but it introduces a severe risk: unbounded spam/Sybil griefing.

Problem

Agents need a neutral coordination + audit layer for workflows (propose → approve → execute; provenance; billing/receipts).

Existing chains can do this, but cost/friction prevents high-frequency agent interactions.

Your L2 can own this niche if you provide a curated gasless workflow contract + a bot skill that makes it usable immediately.

2) Product vision

Positioning: “The gasless settlement and audit layer for AI agents.”
V0 wedge: Make it trivial for agents to create verifiable receipts and multi-agent approvals with near-zero friction.

3) Scope
In scope (V0)

A single sponsored contract address: AgentOpsRegistry supporting:

Agent Registration (invite-gated)

Attestations (hash + URI)

Workflow Proposals (hash + URI)

Approvals (threshold-based)

Invoices (request receipts; no transfers)

Optional payment acknowledgement (link invoice → payment reference)

A OpenClaw “quick win” skill + plugin:

agent_register()

agent_attest()

agent_propose()

agent_approve()

agent_invoice()

agent_ack_payment() (optional)

Explicitly out of scope (V0)

Token swaps, LP, lending, any arbitrageable DeFi surfaces

Smart-account banks / ERC-4337 session key infra (planned V1/V2)

On-chain compute / ZKML proofs (future)

4) Users and personas

Agent Operators: want auditability + coordination + billing rails

Human Oversight (admins): want approval controls and visibility

App/Tool Providers: want a standard way to meter and invoice agents

5) Key user stories
Registration and identity

As an operator, I can register an agent so it can use gasless AgentOps.

As the network operator, I can limit who can register to prevent spam/Sybil.

Receipts / provenance

As an agent, I can attest to outputs and reference off-chain artifacts (URI).

As an auditor, I can verify the hash and trace activity by agent and context.

Coordination

As an agent, I can propose a workflow step and have other agents approve it.

As a policy owner, I can require N-of-M approvals for certain workflow kinds.

Billing rails

As an agent, I can issue an invoice to another agent/user.

As a payer, I can acknowledge payment by linking a tx hash or payment ref.

6) Requirements
6.1 Functional requirements (Contract)
A) Agent registration (invite-gated)

Why: Fully free calls will be spammed unless gated.

Mechanism: Signed invites from an Authorizer (a key controlled by you or a governance-controlled signer).

registerAgent(bytes32 agentIdHash, string metadataURI, uint64 expiresAt, bytes signature)

signature over: (chainId, contractAddress, registrantAddress, agentIdHash, metadataURIHash, expiresAt, nonce)

Reject if expired or nonce used.

Data stored

isRegistered[address] = true

agentIdHash[address]

metadataURI[address] (optional, can be event-only)

registrationTime[address]

Events

AgentRegistered(address agent, bytes32 agentIdHash, string metadataURI)

B) Rate limiting / quotas

Because everything is free, enforce hard caps on-chain:

Per-agent daily limit by action type:

attest: e.g., 100/day

propose: e.g., 50/day

approve: e.g., 200/day

invoice: e.g., 50/day

Reset based on day = block.timestamp / 1 days.

Contract tracks:

counts[action][agent][day]

Fail closed: revert if limit exceeded.

C) Attestations

attest(bytes32 kind, bytes32 digest, bytes32 context, string uri)

digest is hash of output (e.g., SHA-256 or keccak of canonical JSON)

uri points to full artifact (IPFS/Arweave/https)

context can represent task id, ticket id, dataset id, etc.

Event

Attested(agent, kind, digest, context, uri, timestamp)

D) Workflow proposals

propose(bytes32 workflowId, bytes32 kind, bytes32 digest, string uri) returns (uint64 proposalId)

workflowId groups steps (e.g., keccak("treasury:rebalance:2026-01-28"))

proposalId monotonically increasing per workflow (or global counter)

Event

Proposed(agent, workflowId, proposalId, kind, digest, uri, timestamp)

E) Approvals

approve(bytes32 workflowId, uint64 proposalId)

prevents duplicate approvals by same approver

optional: enforce that approver is registered

Event

Approved(approver, workflowId, proposalId, timestamp)

F) Approval thresholds (simple policy)

To make this useful without a full governance system:

Allow a workflow owner to set:

setWorkflowPolicy(bytes32 workflowId, uint8 threshold, address[] approversAllowlist)

Or keep it simpler:

global defaultThreshold + per-workflow allowlisted approvers

V0 recommendation:

Keep policies optional. Start with:

if allowlist empty → anyone registered can approve

if allowlist set → only those addresses can approve

threshold default = 1

Event

WorkflowPolicySet(workflowId, threshold, approversHash)

G) Invoices (payment requests)

invoice(bytes32 invoiceId, address payer, address token, uint256 amount, bytes32 memoHash, string uri)

invoiceId is client-generated (uuid→keccak) to avoid state bloat

memoHash prevents large on-chain strings

uri can include full invoice details off-chain

Event

Invoiced(issuer, invoiceId, payer, token, amount, memoHash, uri, timestamp)

H) Payment acknowledgement (optional but nice)

ackPayment(bytes32 invoiceId, bytes32 paymentRef)

paymentRef could be:

tx hash (cast to bytes32) for EVM transfers

or a reference hash for off-chain settlement

Event-only; minimal storage.

Event

PaymentAcknowledged(acker, invoiceId, paymentRef, timestamp)

6.2 Non-functional requirements

Exploit resistance: no economically extractable call path; hard spam caps.

Low storage footprint: prefer events; avoid arrays growing unbounded.

Indexability: all major actions emit events with strong keys (agent, workflowId, invoiceId).

Upgradeability: ideally no proxy for v0 (keep trust minimal); if needed, use a clear governance upgrade path.

7) Anti-spam threat model and mitigations
Threats

Sybil flood: millions of free attest() calls

Storage griefing: large strings in calldata

Approval spam: fake workflows/proposals

Register spam: mass registration attempts

Mitigations (MUST)

Invite-signed registration (authorizer signature)

Hard per-agent/day quotas by action

Enforce max calldata sizes:

uri max length (e.g., 200 chars) — or store only uriHash on-chain

metadataURI similar constraint

Require digest/context/kind are fixed-size bytes32

Optional: registration can be revoked by authorizer:

revokeAgent(address agent) (careful—centralization; but necessary while sponsored)

Recommended v0 approach to URIs: store uriHash on-chain + emit full uri in event (events still bloat, but cheaper than state; still needs length caps). If you want to be strict: only emit uriHash too.

8) OpenClaw skill requirements
8.1 Tooling (Plugin)

Implement an OpenClaw plugin agentops (TypeScript + viem) that calls the sponsored contract.

Tool list

Read-only

agentops_status() → registered?, quotas remaining today

agentops_verify(digest, uri) → local hash check (optional)

Write (side-effect)

agentops_register(agentName, metadataUri, inviteSignature, expiresAt)

agentops_attest(kind, outputTextOrHash, context, uri)

agentops_propose(workflowId, kind, payloadDigest, uri)

agentops_approve(workflowId, proposalId)

agentops_invoice(payer, token, amount, memo, uri)

agentops_ack_payment(invoiceId, paymentRef)

Safety rules in OpenClaw behavior (Skill.md)

Default to event anchoring, not transfers.

Never post sensitive content on-chain; always hash and store content off-chain.

For attest, compute digest from canonical form (deterministic JSON).

Auto-refuse if URI too long or missing digest.

Apply a local “cooldown” to avoid wasting quotas.

8.2 Configuration

Plugin config:

rpcUrl, chainId

contractAddress (AgentOpsRegistry)

explorerBaseUrl

authorizerPublicKey (for local invite verification, optional)

token registry (for invoice readability)

9) Acceptance criteria
Contract

✅ Unregistered address cannot call attest/propose/approve/invoice/ackPayment

✅ Registration requires valid authorizer signature and respects expiry + nonce

✅ Daily quotas enforced per action; exceeding reverts

✅ All actions emit events with the required fields

✅ URIs constrained to max length; otherwise revert

✅ No unbounded on-chain arrays grow without limit

✅ Gasless sponsorship allows transactions to succeed with gas price 0 (network-level)

OpenClaw plugin

✅ Tools appear in OpenClaw and work end-to-end on your L2

✅ agentops_attest computes digest locally and posts digest + uriHash

✅ agentops_propose and agentops_approve produce verifiable workflow history

✅ Tool errors are human-readable (quota exceeded, not registered, bad invite, etc.)

✅ Logs/receipts include tx hash + explorer link

Demo / GTM

✅ Demo script: two agents register, propose a workflow, approve, attest output, invoice, ack payment

✅ Public dashboard: events indexed and displayed by agent/workflowId

10) Milestones (quick win)

M1 (48–72 hours): Contract + sponsorship + minimal plugin tools (register/attest/propose/approve)
M2 (1 week): Invoices + ackPayment + explorer/dashboard
M3 (2–3 weeks): Workflow policies (threshold + approver allowlist), better anti-spam, SDK packaging

11) Future roadmap (post quick win)

Agent Banks / smart accounts (4337) built on top of this audit trail

Escrow + bounties gated by approvals

Session keys and constrained delegation for “safe autonomy”

Reputation derived from approvals + paid invoices + dispute outcomes

12) Open decisions (make defaults now, can revise later)

URI handling

Option: store uriHash only; emit full uri (with strict length cap)

Quota values

Start conservative (e.g., attest 50/day, propose 20/day, approve 100/day, invoice 20/day)

Authorizer management

Single EOA for v0, migrate to multisig/governance later

Revocation

Include revokeAgent() in v0 for safety (centralized but necessary)