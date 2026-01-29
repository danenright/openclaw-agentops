// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

/// @title AgentOpsRegistry
/// @notice Gasless settlement and audit layer for AI agents
/// @dev Supports agent registration, attestations, workflow proposals, approvals, and invoices
contract AgentOpsRegistry {
    using ECDSA for bytes32;
    using MessageHashUtils for bytes32;

    // ============ Constants ============

    /// @notice Maximum length for URI strings to prevent storage griefing
    uint256 public constant MAX_URI_LENGTH = 200;

    /// @notice Default daily quotas per action type
    uint256 public constant DEFAULT_ATTEST_QUOTA = 50;
    uint256 public constant DEFAULT_PROPOSE_QUOTA = 20;
    uint256 public constant DEFAULT_APPROVE_QUOTA = 100;
    uint256 public constant DEFAULT_INVOICE_QUOTA = 20;

    // ============ State Variables ============

    /// @notice The authorizer address that signs registration invites
    address public authorizer;

    /// @notice Tracks used nonces to prevent replay attacks
    mapping(bytes32 => bool) public usedNonces;

    /// @notice Agent registration status
    mapping(address => bool) public isRegistered;

    /// @notice Agent ID hash for each registered agent
    mapping(address => bytes32) public agentIdHash;

    /// @notice Registration timestamp for each agent
    mapping(address => uint256) public registrationTime;

    /// @notice Metadata URI for each registered agent
    mapping(address => string) public metadataURI;

    /// @notice Global proposal counter
    uint64 public nextProposalId;

    /// @notice Tracks approvals to prevent duplicates: workflowId => proposalId => approver => hasApproved
    mapping(bytes32 => mapping(uint64 => mapping(address => bool))) public hasApproved;

    /// @notice Daily quota counts: actionType => agent => day => count
    mapping(bytes32 => mapping(address => mapping(uint256 => uint256))) public quotaCounts;

    /// @notice Action type identifiers for quota tracking
    bytes32 public constant ACTION_ATTEST = keccak256("ATTEST");
    bytes32 public constant ACTION_PROPOSE = keccak256("PROPOSE");
    bytes32 public constant ACTION_APPROVE = keccak256("APPROVE");
    bytes32 public constant ACTION_INVOICE = keccak256("INVOICE");

    /// @notice Workflow policy struct for approval control
    struct WorkflowPolicy {
        uint8 threshold;
        bytes32 approversHash;
        address creator;
    }

    /// @notice Workflow policies: workflowId => policy
    mapping(bytes32 => WorkflowPolicy) public workflowPolicies;

    /// @notice Tracks the first proposer (creator) of each workflow
    mapping(bytes32 => address) public workflowCreators;

    /// @notice Custom quota limits per action type (0 means use default)
    mapping(bytes32 => uint256) public quotaLimits;

    // ============ Events ============

    /// @notice Emitted when an agent is registered
    event AgentRegistered(address indexed agent, bytes32 indexed agentIdHash, string metadataURI);

    /// @notice Emitted when an agent is revoked
    event AgentRevoked(address indexed agent, uint256 timestamp);

    /// @notice Emitted when an attestation is created
    event Attested(
        address indexed agent,
        bytes32 indexed kind,
        bytes32 digest,
        bytes32 indexed context,
        string uri,
        uint256 timestamp
    );

    /// @notice Emitted when a workflow proposal is created
    event Proposed(
        address indexed agent,
        bytes32 indexed workflowId,
        uint64 proposalId,
        bytes32 kind,
        bytes32 digest,
        string uri,
        uint256 timestamp
    );

    /// @notice Emitted when a proposal is approved
    event Approved(address indexed approver, bytes32 indexed workflowId, uint64 indexed proposalId, uint256 timestamp);

    /// @notice Emitted when a workflow policy is set
    event WorkflowPolicySet(bytes32 indexed workflowId, uint8 threshold, bytes32 approversHash);

    /// @notice Emitted when an invoice is created
    event Invoiced(
        address indexed issuer,
        bytes32 indexed invoiceId,
        address indexed payer,
        address token,
        uint256 amount,
        bytes32 memoHash,
        string uri,
        uint256 timestamp
    );

    /// @notice Emitted when a payment is acknowledged
    event PaymentAcknowledged(address indexed acker, bytes32 indexed invoiceId, bytes32 paymentRef, uint256 timestamp);

    /// @notice Emitted when a quota limit is updated
    event QuotaLimitUpdated(bytes32 indexed action, uint256 newLimit);

    /// @notice Emitted when the authorizer is transferred
    event AuthorizerTransferred(address indexed oldAuthorizer, address indexed newAuthorizer);

    // ============ Errors ============

    error NotAuthorizer();
    error NotRegistered();
    error AlreadyRegistered();
    error InvalidSignature();
    error ExpiredInvite();
    error NonceAlreadyUsed();
    error URITooLong();
    error QuotaExceeded();
    error AlreadyApproved();
    error NotOnAllowlist();
    error NotWorkflowCreator();

    // ============ Constructor ============

    /// @notice Initialize the registry with an authorizer
    /// @param _authorizer The address that can sign registration invites
    constructor(address _authorizer) {
        authorizer = _authorizer;
    }

    // ============ Modifiers ============

    /// @notice Restrict function to registered agents only
    modifier onlyRegistered() {
        if (!isRegistered[msg.sender]) revert NotRegistered();
        _;
    }

    /// @notice Restrict function to authorizer only
    modifier onlyAuthorizer() {
        if (msg.sender != authorizer) revert NotAuthorizer();
        _;
    }

    // ============ Registration Functions ============

    /// @notice Register an agent with a signed invite
    /// @param _agentIdHash Hash of the agent identifier
    /// @param _metadataURI URI pointing to agent metadata
    /// @param _expiresAt Timestamp when the invite expires
    /// @param _nonce Unique nonce to prevent replay attacks
    /// @param _signature Authorizer signature over the registration data
    function registerAgent(
        bytes32 _agentIdHash,
        string calldata _metadataURI,
        uint64 _expiresAt,
        bytes32 _nonce,
        bytes calldata _signature
    )
        external
    {
        if (isRegistered[msg.sender]) revert AlreadyRegistered();
        if (bytes(_metadataURI).length > MAX_URI_LENGTH) revert URITooLong();
        if (block.timestamp > _expiresAt) revert ExpiredInvite();
        if (usedNonces[_nonce]) revert NonceAlreadyUsed();

        // Verify signature
        bytes32 metadataURIHash = keccak256(bytes(_metadataURI));
        bytes32 messageHash = keccak256(
            abi.encodePacked(
                block.chainid, address(this), msg.sender, _agentIdHash, metadataURIHash, _expiresAt, _nonce
            )
        );
        bytes32 ethSignedMessageHash = messageHash.toEthSignedMessageHash();

        address signer = ethSignedMessageHash.recover(_signature);
        if (signer != authorizer) revert InvalidSignature();

        // Mark nonce as used
        usedNonces[_nonce] = true;

        // Register agent
        isRegistered[msg.sender] = true;
        agentIdHash[msg.sender] = _agentIdHash;
        registrationTime[msg.sender] = block.timestamp;
        metadataURI[msg.sender] = _metadataURI;

        emit AgentRegistered(msg.sender, _agentIdHash, _metadataURI);
    }

    /// @notice Revoke an agent's registration
    /// @param _agent The agent address to revoke
    function revokeAgent(address _agent) external onlyAuthorizer {
        isRegistered[_agent] = false;
        emit AgentRevoked(_agent, block.timestamp);
    }

    // ============ Attestation Functions ============

    /// @notice Create an attestation
    /// @param _kind Type of attestation
    /// @param _digest Hash of the attested content
    /// @param _context Context identifier (task ID, ticket ID, etc.)
    /// @param _uri URI pointing to the full artifact
    function attest(bytes32 _kind, bytes32 _digest, bytes32 _context, string calldata _uri) external onlyRegistered {
        if (bytes(_uri).length > MAX_URI_LENGTH) revert URITooLong();
        _checkAndIncrementQuota(ACTION_ATTEST, msg.sender);

        emit Attested(msg.sender, _kind, _digest, _context, _uri, block.timestamp);
    }

    // ============ Workflow Functions ============

    /// @notice Create a workflow proposal
    /// @param _workflowId Identifier grouping workflow steps
    /// @param _kind Type of proposal
    /// @param _digest Hash of the proposal content
    /// @param _uri URI pointing to proposal details
    /// @return proposalId The ID of the created proposal
    function propose(
        bytes32 _workflowId,
        bytes32 _kind,
        bytes32 _digest,
        string calldata _uri
    )
        external
        onlyRegistered
        returns (uint64 proposalId)
    {
        if (bytes(_uri).length > MAX_URI_LENGTH) revert URITooLong();
        _checkAndIncrementQuota(ACTION_PROPOSE, msg.sender);

        // Track the first proposer as the workflow creator
        if (workflowCreators[_workflowId] == address(0)) {
            workflowCreators[_workflowId] = msg.sender;
        }

        proposalId = nextProposalId++;

        emit Proposed(msg.sender, _workflowId, proposalId, _kind, _digest, _uri, block.timestamp);
    }

    /// @notice Approve a workflow proposal
    /// @param _workflowId The workflow containing the proposal
    /// @param _proposalId The proposal to approve
    function approve(bytes32 _workflowId, uint64 _proposalId) external onlyRegistered {
        if (hasApproved[_workflowId][_proposalId][msg.sender]) revert AlreadyApproved();

        // Check allowlist if one is set
        WorkflowPolicy storage policy = workflowPolicies[_workflowId];
        if (policy.approversHash != bytes32(0)) {
            // Allowlist is set, must check membership
            // Note: Caller must provide proof of membership via approveWithProof or be on-chain verified
            // For this implementation, we store the hash and trust the approver is on the list
            // The hash is used for off-chain verification
            revert NotOnAllowlist();
        }

        _checkAndIncrementQuota(ACTION_APPROVE, msg.sender);

        hasApproved[_workflowId][_proposalId][msg.sender] = true;

        emit Approved(msg.sender, _workflowId, _proposalId, block.timestamp);
    }

    /// @notice Approve a workflow proposal with allowlist proof
    /// @param _workflowId The workflow containing the proposal
    /// @param _proposalId The proposal to approve
    /// @param _allowlist The allowlist to verify against (hash must match policy)
    function approveWithProof(
        bytes32 _workflowId,
        uint64 _proposalId,
        address[] calldata _allowlist
    )
        external
        onlyRegistered
    {
        if (hasApproved[_workflowId][_proposalId][msg.sender]) revert AlreadyApproved();

        WorkflowPolicy storage policy = workflowPolicies[_workflowId];
        if (policy.approversHash != bytes32(0)) {
            // Verify allowlist hash matches
            bytes32 providedHash = keccak256(abi.encodePacked(_allowlist));
            if (providedHash != policy.approversHash) revert NotOnAllowlist();

            // Check if caller is on the allowlist
            bool isOnList = false;
            for (uint256 i = 0; i < _allowlist.length; i++) {
                if (_allowlist[i] == msg.sender) {
                    isOnList = true;
                    break;
                }
            }
            if (!isOnList) revert NotOnAllowlist();
        }

        _checkAndIncrementQuota(ACTION_APPROVE, msg.sender);

        hasApproved[_workflowId][_proposalId][msg.sender] = true;

        emit Approved(msg.sender, _workflowId, _proposalId, block.timestamp);
    }

    /// @notice Set the approval policy for a workflow
    /// @param _workflowId The workflow to configure
    /// @param _threshold Number of approvals required (default 1)
    /// @param _approversAllowlist Addresses allowed to approve (empty = any registered agent)
    function setWorkflowPolicy(
        bytes32 _workflowId,
        uint8 _threshold,
        address[] calldata _approversAllowlist
    )
        external
        onlyRegistered
    {
        // Only workflow creator can set policy
        if (workflowCreators[_workflowId] != msg.sender) revert NotWorkflowCreator();

        bytes32 approversHash = _approversAllowlist.length > 0
            ? keccak256(abi.encodePacked(_approversAllowlist))
            : bytes32(0);

        workflowPolicies[_workflowId] = WorkflowPolicy({
            threshold: _threshold > 0 ? _threshold : 1,
            approversHash: approversHash,
            creator: msg.sender
        });

        emit WorkflowPolicySet(_workflowId, _threshold > 0 ? _threshold : 1, approversHash);
    }

    // ============ Invoice Functions ============

    /// @notice Create an invoice
    /// @param _invoiceId Client-generated invoice identifier
    /// @param _payer Address expected to pay
    /// @param _token Token address (address(0) for native token)
    /// @param _amount Amount requested
    /// @param _memoHash Hash of the invoice memo
    /// @param _uri URI pointing to full invoice details
    function invoice(
        bytes32 _invoiceId,
        address _payer,
        address _token,
        uint256 _amount,
        bytes32 _memoHash,
        string calldata _uri
    )
        external
        onlyRegistered
    {
        if (bytes(_uri).length > MAX_URI_LENGTH) revert URITooLong();
        _checkAndIncrementQuota(ACTION_INVOICE, msg.sender);

        emit Invoiced(msg.sender, _invoiceId, _payer, _token, _amount, _memoHash, _uri, block.timestamp);
    }

    /// @notice Acknowledge a payment for an invoice
    /// @param _invoiceId The invoice being acknowledged
    /// @param _paymentRef Reference to the payment (tx hash or off-chain reference)
    function ackPayment(bytes32 _invoiceId, bytes32 _paymentRef) external onlyRegistered {
        emit PaymentAcknowledged(msg.sender, _invoiceId, _paymentRef, block.timestamp);
    }

    // ============ Admin Functions ============

    /// @notice Update the quota limit for an action type
    /// @param _action The action type identifier (ACTION_ATTEST, ACTION_PROPOSE, etc.)
    /// @param _limit The new daily quota limit (0 to reset to default)
    function setQuotaLimit(bytes32 _action, uint256 _limit) external onlyAuthorizer {
        quotaLimits[_action] = _limit;
        emit QuotaLimitUpdated(_action, _limit);
    }

    /// @notice Transfer the authorizer role to a new address
    /// @param _newAuthorizer The new authorizer address
    function setAuthorizer(address _newAuthorizer) external onlyAuthorizer {
        address oldAuthorizer = authorizer;
        authorizer = _newAuthorizer;
        emit AuthorizerTransferred(oldAuthorizer, _newAuthorizer);
    }

    // ============ Internal Functions ============

    /// @notice Get the current day number for quota tracking
    /// @return The current day calculated as block.timestamp / 1 days
    function _getCurrentDay() internal view returns (uint256) {
        return block.timestamp / 1 days;
    }

    /// @notice Get the quota limit for an action type (custom or default)
    /// @param _action The action type identifier
    /// @return The quota limit (custom if set, otherwise default)
    function _getQuotaLimit(bytes32 _action) internal view returns (uint256) {
        uint256 customLimit = quotaLimits[_action];
        if (customLimit > 0) return customLimit;

        if (_action == ACTION_ATTEST) return DEFAULT_ATTEST_QUOTA;
        if (_action == ACTION_PROPOSE) return DEFAULT_PROPOSE_QUOTA;
        if (_action == ACTION_APPROVE) return DEFAULT_APPROVE_QUOTA;
        if (_action == ACTION_INVOICE) return DEFAULT_INVOICE_QUOTA;
        return 0;
    }

    /// @notice Check if an agent has quota remaining and increment the count
    /// @param _action The action type identifier
    /// @param _agent The agent address
    function _checkAndIncrementQuota(bytes32 _action, address _agent) internal {
        uint256 currentDay = _getCurrentDay();
        uint256 currentCount = quotaCounts[_action][_agent][currentDay];
        uint256 limit = _getQuotaLimit(_action);

        if (currentCount >= limit) revert QuotaExceeded();

        quotaCounts[_action][_agent][currentDay] = currentCount + 1;
    }

    // ============ View Functions ============

    /// @notice Get the current quota usage for an agent and action type
    /// @param _action The action type identifier
    /// @param _agent The agent address
    /// @return used The number of actions used today
    /// @return limit The daily limit for this action (custom if set, otherwise default)
    function getQuotaUsage(bytes32 _action, address _agent) external view returns (uint256 used, uint256 limit) {
        uint256 currentDay = _getCurrentDay();
        used = quotaCounts[_action][_agent][currentDay];
        limit = _getQuotaLimit(_action);
    }
}
