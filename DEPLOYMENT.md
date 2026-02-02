# AgentOps Registry Deployment Guide

Deploy the AgentOpsRegistry contract to LightLink networks (Pegasus testnet or Phoenix mainnet).

## Prerequisites

1. **Foundry installed** - [Installation guide](https://book.getfoundry.sh/getting-started/installation)
2. **Private key** with some ETH for deployment gas (even on LightLink, deployment needs gas)
3. **Authorizer address** - The EOA that will sign agent registration invites

## Network Information

| Network | Chain ID | RPC URL | Explorer |
|---------|----------|---------|----------|
| Pegasus (Testnet) | 1891 | `https://replicator.pegasus.lightlink.io/rpc/v1` | https://pegasus.lightlink.io |
| Phoenix (Mainnet) | 1890 | `https://replicator.phoenix.lightlink.io/rpc/v1` | https://phoenix.lightlink.io |

## Step 1: Get Testnet ETH (Pegasus)

For testnet deployment, get Pegasus ETH from:
- LightLink Faucet: https://faucet.pegasus.lightlink.io
- Or bridge from Sepolia via the LightLink bridge

## Step 2: Set Environment Variables

```bash
# Your deployer private key (with ETH for gas)
export PRIVATE_KEY=0x...

# The authorizer address (signs registration invites)
# This can be the same as your deployer, or a separate key
export AUTHORIZER_ADDRESS=0x...

# Optional: For contract verification
export ETHERSCAN_API_KEY=your_api_key
```

### Security Note on Authorizer

The **authorizer** is the most important key in the system:
- It signs invites that allow agents to register
- It can revoke agents
- It can adjust quota limits
- It can transfer the authorizer role

**Recommendation:** Use a separate, secure key for the authorizer (not the same as your deployer).

## Step 3: Build the Contract

```bash
# Ensure dependencies are installed
forge install

# Build
forge build
```

## Step 4: Deploy to Testnet (Pegasus)

```bash
# Dry run (simulation)
forge script script/DeployLightLink.s.sol:DeployLightLink \
  --rpc-url pegasus \
  -vvv

# Actual deployment
forge script script/DeployLightLink.s.sol:DeployLightLink \
  --rpc-url pegasus \
  --private-key $PRIVATE_KEY \
  --broadcast \
  -vvv
```

### Expected Output

```
========================================
  AgentOps Registry Deployment
========================================

Network: Pegasus (Testnet)
Chain ID: 1891
Authorizer: 0x...

========================================
  Deployment Successful!
========================================

Contract Address: 0x...
Authorizer: 0x...

View on Explorer:
  https://pegasus.lightlink.io/address/0x...
```

## Step 5: Save the Contract Address

```bash
# Save for later use
export REGISTRY_ADDRESS=0x...  # Use the address from deployment output
```

## Step 6: Verify Contract (Optional but Recommended)

```bash
forge verify-contract $REGISTRY_ADDRESS \
  src/AgentOpsRegistry.sol:AgentOpsRegistry \
  --chain 1891 \
  --constructor-args $(cast abi-encode "constructor(address)" $AUTHORIZER_ADDRESS) \
  --etherscan-api-key $ETHERSCAN_API_KEY
```

## Step 7: Request Enterprise Mode Whitelisting

This is the critical step to enable **gasless transactions**:

1. **Contact LightLink Team:**
   - Discord: https://discord.gg/lightlink
   - Website: https://lightlink.io/contact
   - Email: Contact via their official channels

2. **Provide:**
   - Your contract address: `$REGISTRY_ADDRESS`
   - Network: Pegasus (testnet) or Phoenix (mainnet)
   - Brief description: "AgentOpsRegistry - Gasless audit/coordination layer for AI agents"

3. **What happens:**
   - LightLink adds your contract to their sponsored whitelist
   - Users can call your contract with `gasPrice: 0`
   - Transactions are processed without requiring ETH from users

## Step 8: Test Gasless Transactions

Once whitelisted, test that gasless works:

```bash
# Create a test registration signature (you'll need the authorizer key)
# Then call registerAgent with gasPrice 0

cast send $REGISTRY_ADDRESS \
  "registerAgent(bytes32,string,uint64,bytes32,bytes)" \
  <agentIdHash> <metadataURI> <expiresAt> <nonce> <signature> \
  --rpc-url pegasus \
  --private-key $AGENT_PRIVATE_KEY \
  --gas-price 0
```

If whitelisting is active, this should succeed without the agent needing ETH.

## Step 9: Configure OpenClaw Plugin

Update `openclaw-plugin/openclaw.plugin.json`:

```json
{
  "rpcUrl": "https://replicator.pegasus.lightlink.io/rpc/v1",
  "chainId": 1891,
  "contractAddress": "0x...",  // Your deployed address
  "explorerBaseUrl": "https://pegasus.lightlink.io"
}
```

---

## Deploy to Mainnet (Phoenix)

When ready for production:

```bash
# Dry run
forge script script/DeployLightLink.s.sol:DeployLightLink \
  --rpc-url phoenix \
  -vvv

# Deploy
forge script script/DeployLightLink.s.sol:DeployLightLink \
  --rpc-url phoenix \
  --private-key $PRIVATE_KEY \
  --broadcast \
  -vvv
```

Then repeat steps 5-9 for mainnet.

---

## Troubleshooting

### "AUTHORIZER_ADDRESS must be set"
```bash
export AUTHORIZER_ADDRESS=0x...
```

### "insufficient funds for gas"
Your deployer wallet needs ETH. Get from faucet (testnet) or bridge (mainnet).

### Verification fails
- Ensure you're using the exact same Solidity version (0.8.28)
- Check optimizer settings match (200 runs)
- Constructor args must be ABI-encoded correctly

### Gasless not working after deployment
- Enterprise Mode whitelisting is required and handled by LightLink team
- Contact them via Discord for status updates
- Test with a small call first

---

## Quick Reference

```bash
# Build
forge build

# Test
forge test

# Deploy to testnet
forge script script/DeployLightLink.s.sol:DeployLightLink --rpc-url pegasus --private-key $PRIVATE_KEY --broadcast

# Deploy to mainnet
forge script script/DeployLightLink.s.sol:DeployLightLink --rpc-url phoenix --private-key $PRIVATE_KEY --broadcast

# Check contract
cast call $REGISTRY_ADDRESS "authorizer()" --rpc-url pegasus

# Run demo
forge script script/Demo.s.sol:Demo --rpc-url pegasus --private-key $PRIVATE_KEY --broadcast
```

---

## Deployment Checklist

- [ ] Private key funded with ETH
- [ ] Authorizer address decided and secured
- [ ] `forge build` succeeds
- [ ] `forge test` passes (141 tests)
- [ ] Deployed to testnet (Pegasus)
- [ ] Contract verified on explorer
- [ ] Enterprise Mode whitelisting requested
- [ ] Gasless transactions tested
- [ ] OpenClaw plugin configured
- [ ] (Production) Deployed to mainnet (Phoenix)
- [ ] (Production) Mainnet whitelisting active
