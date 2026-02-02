/**
 * AgentOps OpenClaw Plugin
 *
 * Provides tools for interacting with the AgentOpsRegistry contract
 * for gasless settlement and audit layer operations.
 */

import type { Address, Hash, Hex } from "viem";
import { AgentOpsClient, createAgentOpsClient } from "./client.js";
import type { AgentOpsConfig, AgentStatus, TxResult } from "./types.js";
import { AgentOpsError } from "./types.js";

// Re-export types and client
export { AgentOpsClient, createAgentOpsClient } from "./client.js";
export type {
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
export { AgentOpsError } from "./types.js";
export { AgentOpsRegistryABI } from "./abi.js";
export {
  loadConfig,
  createConfig,
  createChainConfig,
  CHAIN_CONFIGS,
} from "./config.js";

/**
 * Plugin state
 */
let client: AgentOpsClient | null = null;
let currentConfig: AgentOpsConfig | null = null;

/**
 * OpenClaw Plugin API interface (simplified for type safety)
 */
interface OpenClawPluginApi {
  registerCommand(config: {
    name: string;
    description: string;
    acceptsArgs: boolean;
    requireAuth: boolean;
    handler: (ctx: CommandContext) => Promise<CommandResult> | CommandResult;
  }): void;
  getConfig<T>(): T;
}

interface CommandContext {
  args?: string[];
  user?: { address?: Address };
}

interface CommandResult {
  text: string;
  data?: unknown;
}

/**
 * Initialize the client with config
 */
function ensureClient(api: OpenClawPluginApi): AgentOpsClient {
  const config = api.getConfig<AgentOpsConfig>();

  if (!client || config !== currentConfig) {
    client = createAgentOpsClient(config);
    currentConfig = config;
  }

  return client;
}

/**
 * Format error message for user display
 */
function formatError(error: unknown): string {
  if (error instanceof Error) {
    // Map contract errors to human-readable messages
    const message = error.message;
    if (message.includes("NotRegistered")) return AgentOpsError.NOT_REGISTERED;
    if (message.includes("QuotaExceeded")) return AgentOpsError.QUOTA_EXCEEDED;
    if (message.includes("InvalidSignature")) return AgentOpsError.INVALID_SIGNATURE;
    if (message.includes("ExpiredInvite")) return AgentOpsError.EXPIRED_INVITE;
    if (message.includes("AlreadyRegistered")) return AgentOpsError.ALREADY_REGISTERED;
    if (message.includes("AlreadyApproved")) return AgentOpsError.ALREADY_APPROVED;
    if (message.includes("URITooLong")) return AgentOpsError.URI_TOO_LONG;
    if (message.includes("NotOnAllowlist")) return AgentOpsError.NOT_ON_ALLOWLIST;
    if (message.includes("NotWorkflowCreator")) return AgentOpsError.NOT_WORKFLOW_CREATOR;
    if (message.includes("NonceAlreadyUsed")) return AgentOpsError.NONCE_ALREADY_USED;
    return `Error: ${message}`;
  }
  return "An unknown error occurred";
}

/**
 * Format transaction result for display
 */
function formatTxResult(result: TxResult, action: string): string {
  let text = `${action} successful!\nTransaction: ${result.txHash}`;
  if (result.explorerUrl) {
    text += `\nExplorer: ${result.explorerUrl}`;
  }
  return text;
}

/**
 * Format quota info for display
 */
function formatQuotas(quotas: AgentStatus["quotas"]): string {
  return [
    `  Attest: ${quotas.attest.remaining}/${quotas.attest.limit} remaining`,
    `  Propose: ${quotas.propose.remaining}/${quotas.propose.limit} remaining`,
    `  Approve: ${quotas.approve.remaining}/${quotas.approve.limit} remaining`,
    `  Invoice: ${quotas.invoice.remaining}/${quotas.invoice.limit} remaining`,
  ].join("\n");
}

/**
 * OpenClaw plugin registration function
 */
export default function register(api: OpenClawPluginApi): void {
  // ============ Read-only Tools ============

  /**
   * agentops_status - Get registration status and remaining quotas
   */
  api.registerCommand({
    name: "agentops_status",
    description: "Check agent registration status and remaining daily quotas",
    acceptsArgs: false,
    requireAuth: true,
    handler: async (ctx: CommandContext): Promise<CommandResult> => {
      try {
        const agentClient = ensureClient(api);
        const address = ctx.user?.address;

        if (!address) {
          return { text: "Error: No wallet address available" };
        }

        const status = await agentClient.getAgentStatus(address);

        if (!status.isRegistered) {
          return {
            text: "Agent is NOT registered.\nUse agentops_register to register with an invite signature.",
            data: status,
          };
        }

        const registrationDate = status.registrationTime
          ? new Date(Number(status.registrationTime) * 1000).toISOString()
          : "Unknown";

        return {
          text: [
            "Agent Status: REGISTERED",
            `Address: ${address}`,
            `Registration Time: ${registrationDate}`,
            `Metadata URI: ${status.metadataURI || "None"}`,
            "",
            "Daily Quotas Remaining:",
            formatQuotas(status.quotas),
          ].join("\n"),
          data: status,
        };
      } catch (error) {
        return { text: formatError(error) };
      }
    },
  });

  /**
   * agentops_verify - Verify a digest matches content hash
   */
  api.registerCommand({
    name: "agentops_verify",
    description: "Verify that a digest matches the hash of provided content",
    acceptsArgs: true,
    requireAuth: false,
    handler: async (ctx: CommandContext): Promise<CommandResult> => {
      try {
        const args = ctx.args || [];
        if (args.length < 2) {
          return { text: "Usage: agentops_verify <digest> <content>" };
        }

        const [digest, ...contentParts] = args;
        const content = contentParts.join(" ");

        const agentClient = ensureClient(api);
        const isValid = agentClient.verifyDigest(content, digest as Hash);

        return {
          text: isValid
            ? "Verification PASSED: Content matches the digest"
            : "Verification FAILED: Content does not match the digest",
          data: { isValid, digest, content },
        };
      } catch (error) {
        return { text: formatError(error) };
      }
    },
  });

  // ============ Write Tools ============

  /**
   * agentops_register - Register an agent with invite signature
   */
  api.registerCommand({
    name: "agentops_register",
    description: "Register an agent with an invite signature from the authorizer",
    acceptsArgs: true,
    requireAuth: true,
    handler: async (ctx: CommandContext): Promise<CommandResult> => {
      try {
        const args = ctx.args || [];
        if (args.length < 4) {
          return {
            text: "Usage: agentops_register <agentName> <metadataUri> <inviteSignature> <expiresAt> [nonce]",
          };
        }

        const [agentName, metadataUri, inviteSignature, expiresAtStr, nonce] = args;
        const expiresAt = BigInt(expiresAtStr);

        const agentClient = ensureClient(api);
        const result = await agentClient.register({
          agentName,
          metadataUri,
          inviteSignature: inviteSignature as Hex,
          expiresAt,
          nonce: (nonce || `0x${Date.now().toString(16).padStart(64, "0")}`) as Hash,
        });

        return {
          text: formatTxResult(result, "Agent registration"),
          data: result,
        };
      } catch (error) {
        return { text: formatError(error) };
      }
    },
  });

  /**
   * agentops_attest - Create an attestation
   */
  api.registerCommand({
    name: "agentops_attest",
    description: "Attest to an output with a hash and URI reference. If text is provided (not a 0x hash), it will be hashed using canonical JSON for deterministic verification.",
    acceptsArgs: true,
    requireAuth: true,
    handler: async (ctx: CommandContext): Promise<CommandResult> => {
      try {
        const args = ctx.args || [];
        if (args.length < 4) {
          return {
            text: "Usage: agentops_attest <kind> <outputTextOrHash> <context> <uri>\n\n" +
              "Parameters:\n" +
              "  kind           - Type of attestation (string or bytes32 hash)\n" +
              "  outputTextOrHash - Content to attest (text for auto-hashing, or 0x... hash)\n" +
              "  context        - Context identifier like task ID (string or bytes32 hash)\n" +
              "  uri            - URI pointing to the full artifact (max 200 chars)",
          };
        }

        const [kind, outputTextOrHash, context, uri] = args;

        // Validate URI length before submission
        if (uri.length > 200) {
          return { text: AgentOpsError.URI_TOO_LONG };
        }

        const agentClient = ensureClient(api);
        const result = await agentClient.attest({
          kind,
          outputTextOrHash,
          context,
          uri,
        });

        // Format success message with digest info
        const isTextInput = !outputTextOrHash.startsWith("0x");
        let text = formatTxResult(result, "Attestation");
        text += `\nDigest: ${result.digest}`;
        if (isTextInput) {
          text += " (computed from canonical JSON)";
        }

        return {
          text,
          data: result,
        };
      } catch (error) {
        return { text: formatError(error) };
      }
    },
  });

  /**
   * agentops_propose - Create a workflow proposal
   */
  api.registerCommand({
    name: "agentops_propose",
    description: "Propose a workflow step for multi-agent approval. Returns proposalId for tracking.",
    acceptsArgs: true,
    requireAuth: true,
    handler: async (ctx: CommandContext): Promise<CommandResult> => {
      try {
        const args = ctx.args || [];
        if (args.length < 4) {
          return {
            text: "Usage: agentops_propose <workflowId> <kind> <payloadDigest> <uri>\n\n" +
              "Parameters:\n" +
              "  workflowId     - Workflow identifier (string or bytes32 hash)\n" +
              "  kind           - Type of proposal (string or bytes32 hash)\n" +
              "  payloadDigest  - Hash of the proposal payload (bytes32)\n" +
              "  uri            - URI pointing to full proposal details (max 200 chars)\n\n" +
              "Returns: proposalId, transaction hash, and explorer link",
          };
        }

        const [workflowId, kind, payloadDigest, uri] = args;

        if (uri.length > 200) {
          return { text: AgentOpsError.URI_TOO_LONG };
        }

        const agentClient = ensureClient(api);
        const result = await agentClient.propose({
          workflowId,
          kind,
          payloadDigest: payloadDigest as Hash,
          uri,
        });

        return {
          text: `${formatTxResult(result, "Proposal created")}\nProposal ID: ${result.proposalId}`,
          data: result,
        };
      } catch (error) {
        return { text: formatError(error) };
      }
    },
  });

  /**
   * agentops_approve - Approve a workflow proposal
   */
  api.registerCommand({
    name: "agentops_approve",
    description: "Approve a pending workflow proposal",
    acceptsArgs: true,
    requireAuth: true,
    handler: async (ctx: CommandContext): Promise<CommandResult> => {
      try {
        const args = ctx.args || [];
        if (args.length < 2) {
          return {
            text: "Usage: agentops_approve <workflowId> <proposalId>",
          };
        }

        const [workflowId, proposalIdStr] = args;
        const proposalId = BigInt(proposalIdStr);

        const agentClient = ensureClient(api);
        const result = await agentClient.approve({
          workflowId,
          proposalId,
        });

        return {
          text: formatTxResult(result, "Proposal approved"),
          data: result,
        };
      } catch (error) {
        return { text: formatError(error) };
      }
    },
  });

  /**
   * agentops_invoice - Create an invoice
   */
  api.registerCommand({
    name: "agentops_invoice",
    description: "Create an invoice for payment",
    acceptsArgs: true,
    requireAuth: true,
    handler: async (ctx: CommandContext): Promise<CommandResult> => {
      try {
        const args = ctx.args || [];
        if (args.length < 5) {
          return {
            text: "Usage: agentops_invoice <payer> <token> <amount> <memo> <uri>",
          };
        }

        const [payer, token, amountStr, memo, uri] = args;
        const amount = BigInt(amountStr);

        if (uri.length > 200) {
          return { text: AgentOpsError.URI_TOO_LONG };
        }

        const agentClient = ensureClient(api);
        const result = await agentClient.invoice({
          payer: payer as Address,
          token: token as Address,
          amount,
          memo,
          uri,
        });

        return {
          text: `${formatTxResult(result, "Invoice created")}\nInvoice ID: ${result.invoiceId}`,
          data: result,
        };
      } catch (error) {
        return { text: formatError(error) };
      }
    },
  });

  /**
   * agentops_ack_payment - Acknowledge a payment
   */
  api.registerCommand({
    name: "agentops_ack_payment",
    description: "Acknowledge payment for an invoice",
    acceptsArgs: true,
    requireAuth: true,
    handler: async (ctx: CommandContext): Promise<CommandResult> => {
      try {
        const args = ctx.args || [];
        if (args.length < 2) {
          return {
            text: "Usage: agentops_ack_payment <invoiceId> <paymentRef>",
          };
        }

        const [invoiceId, paymentRef] = args;

        const agentClient = ensureClient(api);
        const result = await agentClient.ackPayment({
          invoiceId: invoiceId as Hash,
          paymentRef: paymentRef as Hash,
        });

        return {
          text: formatTxResult(result, "Payment acknowledged"),
          data: result,
        };
      } catch (error) {
        return { text: formatError(error) };
      }
    },
  });
}

// Export plugin metadata for object-style registration
export const id = "agentops";
export const name = "AgentOps Registry";
export const description = "Gasless settlement and audit layer for AI agents";
