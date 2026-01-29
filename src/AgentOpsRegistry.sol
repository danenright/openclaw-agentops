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

    // ============ Events ============

    /// @notice Emitted when an agent is registered
    event AgentRegistered(address indexed agent, bytes32 indexed agentIdHash, string metadataURI);

    /// @notice Emitted when an agent is revoked
    event AgentRevoked(address indexed agent);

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
        emit AgentRevoked(_agent);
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

        proposalId = nextProposalId++;

        emit Proposed(msg.sender, _workflowId, proposalId, _kind, _digest, _uri, block.timestamp);
    }

    /// @notice Approve a workflow proposal
    /// @param _workflowId The workflow containing the proposal
    /// @param _proposalId The proposal to approve
    function approve(bytes32 _workflowId, uint64 _proposalId) external onlyRegistered {
        if (hasApproved[_workflowId][_proposalId][msg.sender]) revert AlreadyApproved();
        _checkAndIncrementQuota(ACTION_APPROVE, msg.sender);

        hasApproved[_workflowId][_proposalId][msg.sender] = true;

        emit Approved(msg.sender, _workflowId, _proposalId, block.timestamp);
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

    /// @notice Update the authorizer address
    /// @param _newAuthorizer The new authorizer address
    function setAuthorizer(address _newAuthorizer) external onlyAuthorizer {
        authorizer = _newAuthorizer;
    }

    // ============ Internal Functions ============

    /// @notice Get the current day number for quota tracking
    /// @return The current day calculated as block.timestamp / 1 days
    function _getCurrentDay() internal view returns (uint256) {
        return block.timestamp / 1 days;
    }

    /// @notice Get the default quota limit for an action type
    /// @param _action The action type identifier
    /// @return The default quota limit
    function _getDefaultQuota(bytes32 _action) internal pure returns (uint256) {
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
        uint256 limit = _getDefaultQuota(_action);

        if (currentCount >= limit) revert QuotaExceeded();

        quotaCounts[_action][_agent][currentDay] = currentCount + 1;
    }

    // ============ View Functions ============

    /// @notice Get the current quota usage for an agent and action type
    /// @param _action The action type identifier
    /// @param _agent The agent address
    /// @return used The number of actions used today
    /// @return limit The daily limit for this action
    function getQuotaUsage(bytes32 _action, address _agent) external view returns (uint256 used, uint256 limit) {
        uint256 currentDay = _getCurrentDay();
        used = quotaCounts[_action][_agent][currentDay];
        limit = _getDefaultQuota(_action);
    }
}
