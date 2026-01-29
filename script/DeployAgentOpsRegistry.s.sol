// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console} from "forge-std/Script.sol";
import {AgentOpsRegistry} from "../src/AgentOpsRegistry.sol";

contract DeployAgentOpsRegistry is Script {
    function setUp() public {}

    function run() public {
        // Get authorizer from environment or use default for testing
        address authorizer = vm.envOr("AUTHORIZER_ADDRESS", address(0));
        require(authorizer != address(0), "AUTHORIZER_ADDRESS must be set");

        vm.startBroadcast();

        AgentOpsRegistry registry = new AgentOpsRegistry(authorizer);

        console.log("AgentOpsRegistry deployed at:", address(registry));
        console.log("Authorizer:", authorizer);

        vm.stopBroadcast();
    }
}
