;; BankChain - Open Banking Ledger Contract
;; A transparent account balance sharing system for open banking compliance
;; Enables secure balance sharing with privacy controls and audit trails

;; ========================
;; CONSTANTS
;; ========================

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ACCOUNT-EXISTS (err u101))
(define-constant ERR-ACCOUNT-NOT-FOUND (err u102))
(define-constant ERR-INVALID-BALANCE (err u103))
(define-constant ERR-ACCESS-DENIED (err u104))
(define-constant ERR-INVALID-DURATION (err u105))
(define-constant ERR-EXPIRED-ACCESS (err u106))
(define-constant ERR-INVALID-AMOUNT (err u107))
(define-constant ERR-INSUFFICIENT-BALANCE (err u108))
(define-constant ERR-INVALID-PRIVACY-LEVEL (err u109))
(define-constant ERR-BANK-NOT-AUTHORIZED (err u110))

;; Access levels
(define-constant ACCESS-LEVEL-NONE u0)
(define-constant ACCESS-LEVEL-BASIC u1)
(define-constant ACCESS-LEVEL-DETAILED u2)
(define-constant ACCESS-LEVEL-FULL u3)

;; Privacy levels
(define-constant PRIVACY-PUBLIC u0)
(define-constant PRIVACY-SHARED u1)
(define-constant PRIVACY-PRIVATE u2)

;; Maximum values
(define-constant MAX-BALANCE u999999999999999)
(define-constant MAX-ACCESS-DURATION u31536000) ;; 1 year in seconds
(define-constant MIN-ACCESS-DURATION u3600) ;; 1 hour minimum

;; ========================
;; DATA STRUCTURES
;; ========================

;; Account information
(define-map accounts
  { owner: principal }
  {
    bank-name: (string-ascii 64),
    account-type: (string-ascii 32),
    balance: uint,
    privacy-level: uint,
    created-at: uint,
    updated-at: uint,
    is-active: bool
  }
)

;; Access permissions for balance sharing
(define-map access-permissions
  { grantor: principal, grantee: principal }
  {
    access-level: uint,
    granted-at: uint,
    expires-at: uint,
    is-active: bool
  }
)

;; Transaction history
(define-map transaction-history
  { owner: principal, tx-id: uint }
  {
    transaction-type: (string-ascii 32),
    amount: uint,
    previous-balance: uint,
    new-balance: uint,
    timestamp: uint,
    description: (string-ascii 128)
  }
)

;; Authorized banks (can create and manage accounts)
(define-map authorized-banks
  { bank: principal }
  {
    bank-name: (string-ascii 64),
    authorized-at: uint,
    is-active: bool
  }
)

;; Audit logs
(define-map audit-logs
  { log-id: uint }
  {
    actor: principal,
    action: (string-ascii 64),
    target: principal,
    timestamp: uint,
    details: (string-ascii 256)
  }
)

;; ========================
;; DATA VARIABLES
;; ========================

;; Contract owner (system administrator)
(define-data-var contract-owner principal tx-sender)

;; Transaction counter for unique IDs
(define-data-var tx-counter uint u0)

;; Audit log counter
(define-data-var audit-counter uint u0)

;; Contract paused state for emergency stops
(define-data-var contract-paused bool false)

;; ========================
;; PRIVATE FUNCTIONS
;; ========================

;; Check if caller is contract owner
(define-private (is-contract-owner (caller principal))
  (is-eq caller (var-get contract-owner))
)

;; Check if caller is authorized bank
(define-private (is-authorized-bank (caller principal))
  (match (map-get? authorized-banks { bank: caller })
    bank-info (get is-active bank-info)
    false
  )
)

;; Check if contract is not paused
(define-private (is-not-paused)
  (not (var-get contract-paused))
)

;; Validate balance amount
(define-private (is-valid-balance (amount uint))
  (and (> amount u0) (<= amount MAX-BALANCE))
)

;; Validate access duration
(define-private (is-valid-duration (duration uint))
  (and (>= duration MIN-ACCESS-DURATION) (<= duration MAX-ACCESS-DURATION))
)

;; Validate privacy level
(define-private (is-valid-privacy-level (level uint))
  (<= level PRIVACY-PRIVATE)
)

;; Check if access is valid and not expired
(define-private (has-valid-access (grantor principal) (grantee principal))
  (match (map-get? access-permissions { grantor: grantor, grantee: grantee })
    permission
      (and
        (get is-active permission)
        (> (get expires-at permission) stacks-block-height)
      )
    false
  )
)

;; Get next transaction ID
(define-private (get-next-tx-id)
  (let ((current-id (var-get tx-counter)))
    (var-set tx-counter (+ current-id u1))
    current-id
  )
)

;; Get next audit log ID
(define-private (get-next-audit-id)
  (let ((current-id (var-get audit-counter)))
    (var-set audit-counter (+ current-id u1))
    current-id
  )
)

;; Log audit event
(define-private (log-audit-event (actor principal) (action (string-ascii 64)) (target principal) (details (string-ascii 256)))
  (let ((log-id (get-next-audit-id)))
    (map-set audit-logs
      { log-id: log-id }
      {
        actor: actor,
        action: action,
        target: target,
        timestamp: stacks-block-height,
        details: details
      }
    )
    (ok log-id)
  )
)

;; Record transaction in history
(define-private (record-transaction 
  (owner principal) 
  (tx-type (string-ascii 32)) 
  (amount uint) 
  (prev-balance uint) 
  (new-balance uint)
  (desc (string-ascii 128)))
  (let ((tx-id (get-next-tx-id)))
    (map-set transaction-history
      { owner: owner, tx-id: tx-id }
      {
        transaction-type: tx-type,
        amount: amount,
        previous-balance: prev-balance,
        new-balance: new-balance,
        timestamp: stacks-block-height,
        description: desc
      }
    )
    (ok tx-id)
  )
)

;; ========================
;; ADMIN FUNCTIONS
;; ========================

;; Add authorized bank
(define-public (add-authorized-bank (bank principal) (bank-name (string-ascii 64)))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-not-paused) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? authorized-banks { bank: bank })) ERR-ACCOUNT-EXISTS)
    
    (map-set authorized-banks
      { bank: bank }
      {
        bank-name: bank-name,
        authorized-at: stacks-block-height,
        is-active: true
      }
    )
    
    (unwrap-panic (log-audit-event tx-sender "add-authorized-bank" bank bank-name))
    (ok true)
  )
)

;; Remove authorized bank
(define-public (remove-authorized-bank (bank principal))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (map-get? authorized-banks { bank: bank })) ERR-ACCOUNT-NOT-FOUND)
    
    (map-set authorized-banks
      { bank: bank }
      {
        bank-name: "",
        authorized-at: u0,
        is-active: false
      }
    )
    
    (unwrap-panic (log-audit-event tx-sender "remove-authorized-bank" bank ""))
    (ok true)
  )
)

;; Pause/unpause contract
(define-public (set-contract-pause (paused bool))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (var-set contract-paused paused)
    (unwrap-panic (log-audit-event tx-sender "set-contract-pause" tx-sender (if paused "paused" "unpaused")))
    (ok paused)
  )
)

;; Transfer contract ownership
(define-public (transfer-ownership (new-owner principal))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (var-set contract-owner new-owner)
    (unwrap-panic (log-audit-event tx-sender "transfer-ownership" new-owner ""))
    (ok new-owner)
  )
)

;; ========================
;; ACCOUNT MANAGEMENT
;; ========================

;; Create new bank account
(define-public (create-account 
  (owner principal) 
  (bank-name (string-ascii 64)) 
  (account-type (string-ascii 32)) 
  (initial-balance uint)
  (privacy-level uint))
  (begin
    (asserts! (is-authorized-bank tx-sender) ERR-BANK-NOT-AUTHORIZED)
    (asserts! (is-not-paused) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? accounts { owner: owner })) ERR-ACCOUNT-EXISTS)
    (asserts! (is-valid-balance initial-balance) ERR-INVALID-BALANCE)
    (asserts! (is-valid-privacy-level privacy-level) ERR-INVALID-PRIVACY-LEVEL)
    
    (map-set accounts
      { owner: owner }
      {
        bank-name: bank-name,
        account-type: account-type,
        balance: initial-balance,
        privacy-level: privacy-level,
        created-at: stacks-block-height,
        updated-at: stacks-block-height,
        is-active: true
      }
    )
    
    (unwrap-panic (record-transaction owner "create" initial-balance u0 initial-balance "Account created"))
    (unwrap-panic (log-audit-event tx-sender "create-account" owner bank-name))
    (ok true)
  )
)

;; Update account balance
(define-public (update-balance (owner principal) (new-balance uint) (tx-type (string-ascii 32)) (description (string-ascii 128)))
  (begin
    (asserts! (is-authorized-bank tx-sender) ERR-BANK-NOT-AUTHORIZED)
    (asserts! (is-not-paused) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-balance new-balance) ERR-INVALID-BALANCE)
    
    (match (map-get? accounts { owner: owner })
      account
      (let ((prev-balance (get balance account)))
        (map-set accounts
          { owner: owner }
          (merge account {
            balance: new-balance,
            updated-at: stacks-block-height
          })
        )
        
        (unwrap-panic (record-transaction owner tx-type new-balance prev-balance new-balance description))
        (unwrap-panic (log-audit-event tx-sender "update-balance" owner description))
        (ok new-balance)
      )
      ERR-ACCOUNT-NOT-FOUND
    )
  )
)

;; Transfer funds between accounts
(define-public (transfer (from principal) (to principal) (amount uint) (description (string-ascii 128)))
  (begin
    (asserts! (is-authorized-bank tx-sender) ERR-BANK-NOT-AUTHORIZED)
    (asserts! (is-not-paused) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    (match (map-get? accounts { owner: from })
      from-account
      (match (map-get? accounts { owner: to })
        to-account
        (let 
          (
            (from-balance (get balance from-account))
            (to-balance (get balance to-account))
            (new-from-balance (- from-balance amount))
            (new-to-balance (+ to-balance amount))
          )
          (asserts! (>= from-balance amount) ERR-INSUFFICIENT-BALANCE)
          
          ;; Update sender balance
          (map-set accounts
            { owner: from }
            (merge from-account {
              balance: new-from-balance,
              updated-at: stacks-block-height
            })
          )
          
          ;; Update recipient balance
          (map-set accounts
            { owner: to }
            (merge to-account {
              balance: new-to-balance,
              updated-at: stacks-block-height
            })
          )
          
          ;; Record transactions
          (unwrap-panic (record-transaction from "transfer-out" amount from-balance new-from-balance description))
          (unwrap-panic (record-transaction to "transfer-in" amount to-balance new-to-balance description))
          (unwrap-panic (log-audit-event tx-sender "transfer" from description))
          (ok amount)
        )
        ERR-ACCOUNT-NOT-FOUND
      )
      ERR-ACCOUNT-NOT-FOUND
    )
  )
)

;; ========================
;; ACCESS CONTROL
;; ========================

;; Grant access to account balance
(define-public (grant-access (grantee principal) (access-level uint) (duration uint))
  (begin
    (asserts! (is-not-paused) ERR-NOT-AUTHORIZED)
    (asserts! (<= access-level ACCESS-LEVEL-FULL) ERR-INVALID-PRIVACY-LEVEL)
    (asserts! (is-valid-duration duration) ERR-INVALID-DURATION)
    (asserts! (is-some (map-get? accounts { owner: tx-sender })) ERR-ACCOUNT-NOT-FOUND)
    
    (let ((expires-at (+ stacks-block-height duration)))
      (map-set access-permissions
        { grantor: tx-sender, grantee: grantee }
        {
          access-level: access-level,
          granted-at: stacks-block-height,
          expires-at: expires-at,
          is-active: true
        }
      )
      
      (unwrap-panic (log-audit-event tx-sender "grant-access" grantee "Access granted"))
      (ok expires-at)
    )
  )
)

;; Revoke access to account balance
(define-public (revoke-access (grantee principal))
  (begin
    (asserts! (is-not-paused) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (map-get? access-permissions { grantor: tx-sender, grantee: grantee })) ERR-ACCESS-DENIED)
    
    (map-delete access-permissions { grantor: tx-sender, grantee: grantee })
    (unwrap-panic (log-audit-event tx-sender "revoke-access" grantee "Access revoked"))
    (ok true)
  )
)

;; ========================
;; READ FUNCTIONS
;; ========================

;; Get account information (respects privacy and access controls)
(define-read-only (get-account-info (owner principal))
  (match (map-get? accounts { owner: owner })
    account
    (let ((privacy-level (get privacy-level account)))
      (if (or 
            (is-eq tx-sender owner) ;; Owner can always see their info
            (and (is-eq privacy-level PRIVACY-PUBLIC) (get is-active account)) ;; Public accounts
            (and (is-eq privacy-level PRIVACY-SHARED) (has-valid-access owner tx-sender)) ;; Shared with access
          )
        (ok (some account))
        (if (is-eq privacy-level PRIVACY-PRIVATE)
          ERR-ACCESS-DENIED
          (ok none) ;; Hide private accounts
        )
      )
    )
    (ok none)
  )
)

;; Get account balance only
(define-read-only (get-balance (owner principal))
  (match (map-get? accounts { owner: owner })
    account
    (let ((privacy-level (get privacy-level account)))
      (if (or 
            (is-eq tx-sender owner)
            (and (is-eq privacy-level PRIVACY-PUBLIC) (get is-active account))
            (and (is-eq privacy-level PRIVACY-SHARED) (has-valid-access owner tx-sender))
          )
        (ok (some (get balance account)))
        ERR-ACCESS-DENIED
      )
    )
    (ok none)
  )
)

;; Get transaction history
(define-read-only (get-transaction (owner principal) (tx-id uint))
  (if (or (is-eq tx-sender owner) (has-valid-access owner tx-sender))
    (ok (map-get? transaction-history { owner: owner, tx-id: tx-id }))
    ERR-ACCESS-DENIED
  )
)

;; Get access permission details
(define-read-only (get-access-permission (grantor principal) (grantee principal))
  (if (or (is-eq tx-sender grantor) (is-eq tx-sender grantee))
    (ok (map-get? access-permissions { grantor: grantor, grantee: grantee }))
    ERR-ACCESS-DENIED
  )
)

;; Check if bank is authorized
(define-read-only (is-bank-authorized (bank principal))
  (ok (is-authorized-bank bank))
)

;; Get contract info
(define-read-only (get-contract-info)
  (ok {
    owner: (var-get contract-owner),
    paused: (var-get contract-paused),
    tx-counter: (var-get tx-counter),
    audit-counter: (var-get audit-counter)
  })
)
