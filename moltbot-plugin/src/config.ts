import type { Address } from "viem";
import type { AgentOpsConfig } from "./types.js";
import { readFileSync, existsSync } from "fs";
import { join } from "path";

/**
 * Environment variable names for configuration
 */
const ENV_VARS = {
  RPC_URL: "AGENTOPS_RPC_URL",
  CHAIN_ID: "AGENTOPS_CHAIN_ID",
  CONTRACT_ADDRESS: "AGENTOPS_CONTRACT_ADDRESS",
  EXPLORER_BASE_URL: "AGENTOPS_EXPLORER_BASE_URL",
  AUTHORIZER_PUBLIC_KEY: "AGENTOPS_AUTHORIZER_PUBLIC_KEY",
} as const;

/**
 * Default config file names to search for
 */
const CONFIG_FILE_NAMES = [
  "agentops.config.json",
  ".agentopsrc",
  ".agentopsrc.json",
] as const;

/**
 * Configuration file schema
 */
interface ConfigFile {
  rpcUrl?: string;
  chainId?: number;
  contractAddress?: string;
  explorerBaseUrl?: string;
  authorizerPublicKey?: string;
}

/**
 * Load configuration from environment variables
 */
function loadFromEnv(): Partial<AgentOpsConfig> {
  const config: Partial<AgentOpsConfig> = {};

  const rpcUrl = process.env[ENV_VARS.RPC_URL];
  if (rpcUrl) config.rpcUrl = rpcUrl;

  const chainId = process.env[ENV_VARS.CHAIN_ID];
  if (chainId) config.chainId = parseInt(chainId, 10);

  const contractAddress = process.env[ENV_VARS.CONTRACT_ADDRESS];
  if (contractAddress) config.contractAddress = contractAddress as Address;

  const explorerBaseUrl = process.env[ENV_VARS.EXPLORER_BASE_URL];
  if (explorerBaseUrl) config.explorerBaseUrl = explorerBaseUrl;

  const authorizerPublicKey = process.env[ENV_VARS.AUTHORIZER_PUBLIC_KEY];
  if (authorizerPublicKey) config.authorizerPublicKey = authorizerPublicKey as Address;

  return config;
}

/**
 * Load configuration from a JSON file
 */
function loadFromFile(filePath: string): Partial<AgentOpsConfig> {
  try {
    const content = readFileSync(filePath, "utf-8");
    const parsed: ConfigFile = JSON.parse(content);

    const config: Partial<AgentOpsConfig> = {};

    if (parsed.rpcUrl) config.rpcUrl = parsed.rpcUrl;
    if (parsed.chainId) config.chainId = parsed.chainId;
    if (parsed.contractAddress) config.contractAddress = parsed.contractAddress as Address;
    if (parsed.explorerBaseUrl) config.explorerBaseUrl = parsed.explorerBaseUrl;
    if (parsed.authorizerPublicKey) config.authorizerPublicKey = parsed.authorizerPublicKey as Address;

    return config;
  } catch {
    return {};
  }
}

/**
 * Find config file in common locations
 */
function findConfigFile(basePath?: string): string | null {
  const searchPaths = [
    basePath || process.cwd(),
    join(basePath || process.cwd(), "config"),
    process.env.HOME ? join(process.env.HOME, ".config", "agentops") : null,
  ].filter((p): p is string => p !== null);

  for (const searchPath of searchPaths) {
    for (const fileName of CONFIG_FILE_NAMES) {
      const fullPath = join(searchPath, fileName);
      if (existsSync(fullPath)) {
        return fullPath;
      }
    }
  }

  return null;
}

/**
 * Validate that all required configuration fields are present
 */
function validateConfig(config: Partial<AgentOpsConfig>): config is AgentOpsConfig {
  const required: (keyof AgentOpsConfig)[] = ["rpcUrl", "chainId", "contractAddress"];
  const missing = required.filter((key) => config[key] === undefined);

  if (missing.length > 0) {
    throw new Error(
      `Missing required configuration: ${missing.join(", ")}. ` +
        `Set via environment variables (${missing.map((k) => ENV_VARS[k.toUpperCase() as keyof typeof ENV_VARS] || k).join(", ")}) ` +
        `or config file (agentops.config.json).`
    );
  }

  return true;
}

/**
 * Load configuration from environment and/or config file
 *
 * Priority (highest to lowest):
 * 1. Environment variables
 * 2. Config file (agentops.config.json, .agentopsrc, .agentopsrc.json)
 * 3. Default values
 *
 * @param configPath Optional path to config file or directory to search
 * @returns Validated AgentOpsConfig
 */
export function loadConfig(configPath?: string): AgentOpsConfig {
  // Start with empty config
  let config: Partial<AgentOpsConfig> = {};

  // Load from file if found
  const configFile = configPath && existsSync(configPath) && !configPath.endsWith(".json")
    ? findConfigFile(configPath)
    : configPath || findConfigFile();

  if (configFile) {
    config = { ...config, ...loadFromFile(configFile) };
  }

  // Override with environment variables (higher priority)
  config = { ...config, ...loadFromEnv() };

  // Validate and return
  if (validateConfig(config)) {
    return config;
  }

  // This line is unreachable but satisfies TypeScript
  throw new Error("Invalid configuration");
}

/**
 * Create a config object from explicit values
 * Useful for programmatic configuration
 */
export function createConfig(options: {
  rpcUrl: string;
  chainId: number;
  contractAddress: Address;
  explorerBaseUrl?: string;
  authorizerPublicKey?: Address;
}): AgentOpsConfig {
  return {
    rpcUrl: options.rpcUrl,
    chainId: options.chainId,
    contractAddress: options.contractAddress,
    explorerBaseUrl: options.explorerBaseUrl,
    authorizerPublicKey: options.authorizerPublicKey,
  };
}

/**
 * Known chain configurations
 */
export const CHAIN_CONFIGS = {
  // Local Anvil default
  anvil: {
    chainId: 31337,
    rpcUrl: "http://127.0.0.1:8545",
    explorerBaseUrl: undefined,
  },
  // Ethereum Mainnet
  mainnet: {
    chainId: 1,
    rpcUrl: "https://eth.llamarpc.com",
    explorerBaseUrl: "https://etherscan.io",
  },
  // Sepolia Testnet
  sepolia: {
    chainId: 11155111,
    rpcUrl: "https://rpc.sepolia.org",
    explorerBaseUrl: "https://sepolia.etherscan.io",
  },
  // Base Mainnet
  base: {
    chainId: 8453,
    rpcUrl: "https://mainnet.base.org",
    explorerBaseUrl: "https://basescan.org",
  },
  // Base Sepolia Testnet
  baseSepolia: {
    chainId: 84532,
    rpcUrl: "https://sepolia.base.org",
    explorerBaseUrl: "https://sepolia.basescan.org",
  },
} as const;

/**
 * Create config for a known chain
 */
export function createChainConfig(
  chain: keyof typeof CHAIN_CONFIGS,
  contractAddress: Address,
  authorizerPublicKey?: Address
): AgentOpsConfig {
  const chainConfig = CHAIN_CONFIGS[chain];
  return {
    rpcUrl: chainConfig.rpcUrl,
    chainId: chainConfig.chainId,
    contractAddress,
    explorerBaseUrl: chainConfig.explorerBaseUrl,
    authorizerPublicKey,
  };
}
