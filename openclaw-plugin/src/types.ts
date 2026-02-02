import type { Address, Hash, Hex } from "viem";

/**
 * Plugin configuration schema
 */
export interface AgentOpsConfig {
  /** RPC URL for the target chain */
  rpcUrl: string;
  /** Chain ID of the target network */
  chainId: number;
  /** Address of the AgentOpsRegistry contract */
  contractAddress: Address;
  /** Base URL for the block explorer (optional) */
  explorerBaseUrl?: string;
  /** Public key of the authorizer for invite verification (optional) */
  authorizerPublicKey?: Address;
}

/**
 * Agent status information
 */
export interface AgentStatus {
  isRegistered: boolean;
  agentIdHash: Hash | null;
  registrationTime: bigint | null;
  metadataURI: string | null;
  quotas: {
    attest: QuotaInfo;
    propose: QuotaInfo;
    approve: QuotaInfo;
    invoice: QuotaInfo;
  };
}

/**
 * Quota usage information
 */
export interface QuotaInfo {
  used: bigint;
  limit: bigint;
  remaining: bigint;
}

/**
 * Registration parameters
 */
export interface RegisterParams {
  agentName: string;
  metadataUri: string;
  inviteSignature: Hex;
  expiresAt: bigint;
  nonce: Hash;
}

/**
 * Attestation parameters
 */
export interface AttestParams {
  kind: string | Hash;
  outputTextOrHash: string | Hash;
  context: string | Hash;
  uri: string;
}

/**
 * Proposal parameters
 */
export interface ProposeParams {
  workflowId: string | Hash;
  kind: string | Hash;
  payloadDigest: Hash;
  uri: string;
}

/**
 * Approval parameters
 */
export interface ApproveParams {
  workflowId: string | Hash;
  proposalId: bigint;
}

/**
 * Invoice parameters
 */
export interface InvoiceParams {
  payer: Address;
  token: Address;
  amount: bigint;
  memo: string;
  uri: string;
}

/**
 * Payment acknowledgment parameters
 */
export interface AckPaymentParams {
  invoiceId: Hash;
  paymentRef: Hash;
}

/**
 * Transaction result with explorer link
 */
export interface TxResult {
  txHash: Hash;
  explorerUrl: string | null;
  success: boolean;
}

/**
 * Error codes for human-readable messages
 */
export enum AgentOpsError {
  NOT_REGISTERED = "Agent is not registered. Please register first using agentops_register.",
  QUOTA_EXCEEDED = "Daily quota exceeded for this action. Try again tomorrow.",
  INVALID_SIGNATURE = "Invalid invite signature. Please request a new invite from the authorizer.",
  EXPIRED_INVITE = "Registration invite has expired. Please request a new invite.",
  ALREADY_REGISTERED = "Agent is already registered at this address.",
  ALREADY_APPROVED = "You have already approved this proposal.",
  URI_TOO_LONG = "URI exceeds maximum length of 200 characters.",
  NOT_ON_ALLOWLIST = "You are not on the approvers allowlist for this workflow.",
  NOT_WORKFLOW_CREATOR = "Only the workflow creator can set the policy.",
  NONCE_ALREADY_USED = "This registration nonce has already been used.",
}
