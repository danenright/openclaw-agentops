// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console} from "forge-std/Script.sol";
import {AgentOpsRegistry} from "../src/AgentOpsRegistry.sol";

/// @title Deploy Script for LightLink Networks
/// @notice Deploys AgentOpsRegistry to LightLink Pegasus (testnet) or Phoenix (mainnet)
/// @dev Run with: forge script script/DeployLightLink.s.sol:DeployLightLink --rpc-url <pegasus|phoenix> --broadcast
contract DeployLightLink is Script {
    // LightLink Chain IDs
    uint256 constant PEGASUS_CHAIN_ID = 1891; // Testnet
    uint256 constant PHOENIX_CHAIN_ID = 1890; // Mainnet

    // Explorer URLs
    string constant PEGASUS_EXPLORER = "https://pegasus.lightlink.io";
    string constant PHOENIX_EXPLORER = "https://phoenix.lightlink.io";

    function setUp() public {}

    function run() public {
        // Get configuration from environment
        address authorizer = vm.envOr("AUTHORIZER_ADDRESS", address(0));
        require(authorizer != address(0), "AUTHORIZER_ADDRESS must be set");

        // Determine network
        uint256 chainId = block.chainid;
        string memory networkName;
        string memory explorerUrl;

        if (chainId == PEGASUS_CHAIN_ID) {
            networkName = "Pegasus (Testnet)";
            explorerUrl = PEGASUS_EXPLORER;
        } else if (chainId == PHOENIX_CHAIN_ID) {
            networkName = "Phoenix (Mainnet)";
            explorerUrl = PHOENIX_EXPLORER;
        } else {
            networkName = "Unknown";
            explorerUrl = "";
        }

        console.log("");
        console.log("========================================");
        console.log("  AgentOps Registry Deployment");
        console.log("========================================");
        console.log("");
        console.log("Network:", networkName);
        console.log("Chain ID:", chainId);
        console.log("Authorizer:", authorizer);
        console.log("");

        // Deploy
        vm.startBroadcast();

        AgentOpsRegistry registry = new AgentOpsRegistry(authorizer);

        vm.stopBroadcast();

        // Output deployment info
        console.log("========================================");
        console.log("  Deployment Successful!");
        console.log("========================================");
        console.log("");
        console.log("Contract Address:", address(registry));
        console.log("Authorizer:", authorizer);
        console.log("");

        if (bytes(explorerUrl).length > 0) {
            console.log("View on Explorer:");
            console.log(string.concat("  ", explorerUrl, "/address/", vm.toString(address(registry))));
            console.log("");
        }

        console.log("========================================");
        console.log("  NEXT STEPS");
        console.log("========================================");
        console.log("");
        console.log("1. Save your contract address:");
        console.log("   export REGISTRY_ADDRESS=", vm.toString(address(registry)));
        console.log("");
        console.log("2. Request Enterprise Mode whitelisting from LightLink:");
        console.log("   - Contact: https://lightlink.io/contact or Discord");
        console.log("   - Provide contract address for gasless sponsorship");
        console.log("");
        console.log("3. Verify contract on explorer (optional):");
        console.log(
            string.concat(
                "   forge verify-contract ",
                vm.toString(address(registry)),
                " src/AgentOpsRegistry.sol:AgentOpsRegistry --chain ",
                vm.toString(chainId),
                " --constructor-args $(cast abi-encode 'constructor(address)' ",
                vm.toString(authorizer),
                ")"
            )
        );
        console.log("");
        console.log("4. Update openclaw-plugin config with:");
        console.log("   contractAddress:", vm.toString(address(registry)));
        console.log(string.concat("   chainId: ", vm.toString(chainId)));
        console.log("");
    }
}

/// @title Deploy Script for LightLink Pegasus Testnet (Convenience)
contract DeployPegasus is DeployLightLink {}

/// @title Deploy Script for LightLink Phoenix Mainnet (Convenience)
contract DeployPhoenix is DeployLightLink {}
