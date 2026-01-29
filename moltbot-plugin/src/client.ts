import {
  createPublicClient,
  createWalletClient,
  http,
  keccak256,
  toHex,
  type PublicClient,
  type WalletClient,
  type Address,
  type Hash,
  type Hex,
  type Chain,
  type Account,
  type Transport,
} from "viem";
import { AgentOpsRegistryABI } from "./abi.js";
import type {
  AgentOpsConfig,
  AgentStatus,
  QuotaInfo,
  TxResult,
  RegisterParams,
  AttestParams,
  ProposeParams,
  ApproveParams,
  InvoiceParams,
  AckPaymentParams,
} from "./types.js";

/**
 * Action type hashes used for quota tracking
 */
const ACTION_TYPES = {
  ATTEST: keccak256(toHex("ATTEST")),
  PROPOSE: keccak256(toHex("PROPOSE")),
  APPROVE: keccak256(toHex("APPROVE")),
  INVOICE: keccak256(toHex("INVOICE")),
} as const;

/**
 * AgentOps client for interacting with the AgentOpsRegistry contract
 */
export class AgentOpsClient {
  private publicClient: PublicClient;
  private walletClient: WalletClient<Transport, Chain, Account> | null = null;
  private config: AgentOpsConfig;

  constructor(config: AgentOpsConfig) {
    this.config = config;

    // Create public client for read operations
    this.publicClient = createPublicClient({
      transport: http(config.rpcUrl),
    });
  }

  /**
   * Set the wallet client for write operations
   */
  setWalletClient(walletClient: WalletClient<Transport, Chain, Account>): void {
    this.walletClient = walletClient;
  }

  /**
   * Create a wallet client from a private key
   */
  createWalletFromPrivateKey(
    privateKey: Hex,
    chain: Chain
  ): WalletClient<Transport, Chain, Account> {
    const { privateKeyToAccount } = require("viem/accounts") as typeof import("viem/accounts");
    const account = privateKeyToAccount(privateKey);
    const client = createWalletClient({
      account,
      chain,
      transport: http(this.config.rpcUrl),
    });
    this.walletClient = client as WalletClient<Transport, Chain, Account>;
    return this.walletClient;
  }

  /**
   * Get the explorer URL for a transaction
   */
  private getExplorerUrl(txHash: Hash): string | null {
    if (!this.config.explorerBaseUrl) return null;
    return `${this.config.explorerBaseUrl}/tx/${txHash}`;
  }

  /**
   * Convert string to bytes32 hash if not already a hash
   */
  private toBytes32(value: string | Hash): Hash {
    if (value.startsWith("0x") && value.length === 66) {
      return value as Hash;
    }
    return keccak256(toHex(value));
  }

  /**
   * Convert a value to canonical JSON string for deterministic hashing.
   * Sorts object keys alphabetically at all nesting levels.
   */
  private toCanonicalJson(value: unknown): string {
    return JSON.stringify(value, (_, v) => {
      if (v && typeof v === "object" && !Array.isArray(v)) {
        return Object.keys(v)
          .sort()
          .reduce((sorted: Record<string, unknown>, key) => {
            sorted[key] = v[key];
            return sorted;
          }, {});
      }
      return v;
    });
  }

  /**
   * Compute digest from text, using canonical JSON if the text is valid JSON.
   * Returns keccak256 hash of the canonical representation.
   */
  computeDigest(text: string): Hash {
    let canonicalText: string;
    try {
      // Attempt to parse as JSON
      const parsed = JSON.parse(text);
      // Convert to canonical JSON (sorted keys)
      canonicalText = this.toCanonicalJson(parsed);
    } catch {
      // Not valid JSON, use text as-is
      canonicalText = text;
    }
    return keccak256(toHex(canonicalText));
  }

  // ============ Read Functions ============

  /**
   * Get agent status including registration and quota information
   */
  async getAgentStatus(agentAddress: Address): Promise<AgentStatus> {
    const [isRegistered, agentIdHash, registrationTime, metadataURI] = await Promise.all([
      this.publicClient.readContract({
        address: this.config.contractAddress,
        abi: AgentOpsRegistryABI,
        functionName: "isRegistered",
        args: [agentAddress],
      }),
      this.publicClient.readContract({
        address: this.config.contractAddress,
        abi: AgentOpsRegistryABI,
        functionName: "agentIdHash",
        args: [agentAddress],
      }),
      this.publicClient.readContract({
        address: this.config.contractAddress,
        abi: AgentOpsRegistryABI,
        functionName: "registrationTime",
        args: [agentAddress],
      }),
      this.publicClient.readContract({
        address: this.config.contractAddress,
        abi: AgentOpsRegistryABI,
        functionName: "metadataURI",
        args: [agentAddress],
      }),
    ]);

    const quotas = await this.getQuotaStatus(agentAddress);

    return {
      isRegistered,
      agentIdHash: isRegistered ? (agentIdHash as Hash) : null,
      registrationTime: isRegistered ? registrationTime : null,
      metadataURI: isRegistered ? metadataURI : null,
      quotas,
    };
  }

  /**
   * Get quota usage for all action types
   */
  async getQuotaStatus(agentAddress: Address): Promise<AgentStatus["quotas"]> {
    const [attest, propose, approve, invoice] = await Promise.all([
      this.getQuotaInfo(ACTION_TYPES.ATTEST, agentAddress),
      this.getQuotaInfo(ACTION_TYPES.PROPOSE, agentAddress),
      this.getQuotaInfo(ACTION_TYPES.APPROVE, agentAddress),
      this.getQuotaInfo(ACTION_TYPES.INVOICE, agentAddress),
    ]);

    return { attest, propose, approve, invoice };
  }

  /**
   * Get quota info for a specific action type
   */
  private async getQuotaInfo(action: Hash, agentAddress: Address): Promise<QuotaInfo> {
    const [used, limit] = await this.publicClient.readContract({
      address: this.config.contractAddress,
      abi: AgentOpsRegistryABI,
      functionName: "getQuotaUsage",
      args: [action, agentAddress],
    });

    return {
      used,
      limit,
      remaining: limit > used ? limit - used : 0n,
    };
  }

  /**
   * Verify a digest matches the content hash
   */
  verifyDigest(content: string, expectedDigest: Hash): boolean {
    const computedDigest = keccak256(toHex(content));
    return computedDigest.toLowerCase() === expectedDigest.toLowerCase();
  }

  // ============ Write Functions ============

  /**
   * Register an agent with signed invite
   */
  async register(params: RegisterParams): Promise<TxResult> {
    if (!this.walletClient?.account) {
      throw new Error("Wallet client not configured. Call setWalletClient first.");
    }

    const agentIdHash = keccak256(toHex(params.agentName));

    const txHash = await this.walletClient.writeContract({
      address: this.config.contractAddress,
      abi: AgentOpsRegistryABI,
      functionName: "registerAgent",
      args: [agentIdHash, params.metadataUri, params.expiresAt, params.nonce, params.inviteSignature],
    });

    return {
      txHash,
      explorerUrl: this.getExplorerUrl(txHash),
      success: true,
    };
  }

  /**
   * Create an attestation
   */
  async attest(params: AttestParams): Promise<TxResult & { digest: Hash }> {
    if (!this.walletClient?.account) {
      throw new Error("Wallet client not configured. Call setWalletClient first.");
    }

    const kind = this.toBytes32(params.kind);
    const context = this.toBytes32(params.context);

    // Compute digest from content using canonical JSON if text provided
    const digest =
      typeof params.outputTextOrHash === "string" && !params.outputTextOrHash.startsWith("0x")
        ? this.computeDigest(params.outputTextOrHash)
        : (params.outputTextOrHash as Hash);

    const txHash = await this.walletClient.writeContract({
      address: this.config.contractAddress,
      abi: AgentOpsRegistryABI,
      functionName: "attest",
      args: [kind, digest, context, params.uri],
    });

    return {
      txHash,
      explorerUrl: this.getExplorerUrl(txHash),
      success: true,
      digest,
    };
  }

  /**
   * Create a workflow proposal
   */
  async propose(params: ProposeParams): Promise<TxResult & { proposalId: bigint }> {
    if (!this.walletClient?.account) {
      throw new Error("Wallet client not configured. Call setWalletClient first.");
    }

    const workflowId = this.toBytes32(params.workflowId);
    const kind = this.toBytes32(params.kind);

    const txHash = await this.walletClient.writeContract({
      address: this.config.contractAddress,
      abi: AgentOpsRegistryABI,
      functionName: "propose",
      args: [workflowId, kind, params.payloadDigest, params.uri],
    });

    // Wait for receipt to extract proposalId from event logs
    const receipt = await this.publicClient.waitForTransactionReceipt({ hash: txHash });

    // Parse the Proposed event to get proposalId
    // Event signature: Proposed(address indexed agent, bytes32 indexed workflowId, uint64 proposalId, ...)
    let proposalId = 0n;
    for (const log of receipt.logs) {
      // Check if this log is from our contract
      if (log.address.toLowerCase() === this.config.contractAddress.toLowerCase()) {
        // Proposed event topic: keccak256("Proposed(address,bytes32,uint64,bytes32,bytes32,string,uint256)")
        const proposedEventTopic = keccak256(
          toHex("Proposed(address,bytes32,uint64,bytes32,bytes32,string,uint256)")
        );
        if (log.topics[0] === proposedEventTopic) {
          // proposalId is the first non-indexed data field (uint64)
          // The data contains: proposalId (uint64), kind (bytes32), digest (bytes32), uri (string), timestamp (uint256)
          // uint64 is padded to 32 bytes in ABI encoding
          const dataWithoutPrefix = log.data.slice(2); // Remove 0x
          const proposalIdHex = dataWithoutPrefix.slice(0, 64); // First 32 bytes (64 hex chars)
          proposalId = BigInt("0x" + proposalIdHex);
          break;
        }
      }
    }

    return {
      txHash,
      explorerUrl: this.getExplorerUrl(txHash),
      success: true,
      proposalId,
    };
  }

  /**
   * Approve a workflow proposal
   */
  async approve(params: ApproveParams): Promise<TxResult> {
    if (!this.walletClient?.account) {
      throw new Error("Wallet client not configured. Call setWalletClient first.");
    }

    const workflowId = this.toBytes32(params.workflowId);

    const txHash = await this.walletClient.writeContract({
      address: this.config.contractAddress,
      abi: AgentOpsRegistryABI,
      functionName: "approve",
      args: [workflowId, params.proposalId],
    });

    return {
      txHash,
      explorerUrl: this.getExplorerUrl(txHash),
      success: true,
    };
  }

  /**
   * Generate a UUID v4 string
   */
  private generateUUID(): string {
    // Use crypto.randomUUID if available (Node 18+, modern browsers)
    if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") {
      return crypto.randomUUID();
    }
    // Fallback: generate UUID v4 format using random bytes
    const bytes = new Uint8Array(16);
    if (typeof crypto !== "undefined" && typeof crypto.getRandomValues === "function") {
      crypto.getRandomValues(bytes);
    } else {
      // Last resort: Math.random (less secure but functional)
      for (let i = 0; i < 16; i++) {
        bytes[i] = Math.floor(Math.random() * 256);
      }
    }
    // Set version (4) and variant (RFC4122)
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;

    const hex = Array.from(bytes)
      .map((b) => b.toString(16).padStart(2, "0"))
      .join("");
    return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
  }

  /**
   * Create an invoice
   */
  async invoice(params: InvoiceParams): Promise<TxResult & { invoiceId: Hash }> {
    if (!this.walletClient?.account) {
      throw new Error("Wallet client not configured. Call setWalletClient first.");
    }

    // Generate invoice ID from UUID for uniqueness
    const uuid = this.generateUUID();
    const invoiceId = keccak256(toHex(uuid));
    const memoHash = keccak256(toHex(params.memo));

    const txHash = await this.walletClient.writeContract({
      address: this.config.contractAddress,
      abi: AgentOpsRegistryABI,
      functionName: "invoice",
      args: [invoiceId, params.payer, params.token, params.amount, memoHash, params.uri],
    });

    return {
      txHash,
      explorerUrl: this.getExplorerUrl(txHash),
      success: true,
      invoiceId,
    };
  }

  /**
   * Acknowledge a payment
   */
  async ackPayment(params: AckPaymentParams): Promise<TxResult> {
    if (!this.walletClient?.account) {
      throw new Error("Wallet client not configured. Call setWalletClient first.");
    }

    const txHash = await this.walletClient.writeContract({
      address: this.config.contractAddress,
      abi: AgentOpsRegistryABI,
      functionName: "ackPayment",
      args: [params.invoiceId, params.paymentRef],
    });

    return {
      txHash,
      explorerUrl: this.getExplorerUrl(txHash),
      success: true,
    };
  }
}

/**
 * Create a new AgentOps client instance
 */
export function createAgentOpsClient(config: AgentOpsConfig): AgentOpsClient {
  return new AgentOpsClient(config);
}
