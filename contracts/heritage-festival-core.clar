;; Heritage Festival DAO - Community-driven cultural festival governance
;; A decentralized system for proposing, voting on, and funding cultural festivals

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-insufficient-balance (err u102))
(define-constant err-already-voted (err u103))
(define-constant err-voting-closed (err u104))
(define-constant err-voting-not-ended (err u105))
(define-constant err-proposal-not-approved (err u106))
(define-constant err-insufficient-tokens (err u107))
(define-constant err-invalid-amount (err u108))
(define-constant err-already-executed (err u109))
(define-constant err-festival-not-approved (err u110))
(define-constant err-unauthorized (err u111))
(define-constant err-invalid-parameters (err u112))

;; Token configuration
(define-constant token-price u1000000) ;; 1 STX per token
(define-constant min-proposal-tokens u10) ;; Minimum tokens to create proposal

;; Data Variables
(define-data-var treasury-balance uint u0)
(define-data-var total-token-supply uint u0)
(define-data-var proposal-counter uint u0)
(define-data-var festival-counter uint u0)

;; Data Maps

;; Track token balances for governance
(define-map token-balances
  principal
  uint
)

;; Store festival proposals
(define-map proposals
  uint ;; proposal-id
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    funding-amount: uint,
    voting-start: uint,
    voting-end: uint,
    votes-for: uint,
    votes-against: uint,
    executed: bool,
    approved: bool,
    created-at: uint
  }
)

;; Track votes per proposal per user
(define-map votes
  {proposal-id: uint, voter: principal}
  {vote-weight: uint, vote-for: bool}
)

;; Track approved festivals
(define-map festivals
  uint ;; festival-id
  {
    proposal-id: uint,
    organizer: principal,
    name: (string-ascii 100),
    location: (string-ascii 100),
    date: uint,
    funding-allocated: uint,
    completed: bool,
    verified: bool
  }
)

;; Track which proposals created which festivals
(define-map proposal-to-festival
  uint ;; proposal-id
  uint ;; festival-id
)

;; Read-only functions

(define-read-only (get-token-balance (account principal))
  (ok (default-to u0 (map-get? token-balances account)))
)

(define-read-only (get-treasury-balance)
  (ok (var-get treasury-balance))
)

(define-read-only (get-total-supply)
  (ok (var-get total-token-supply))
)

(define-read-only (get-proposal (proposal-id uint))
  (ok (map-get? proposals proposal-id))
)

(define-read-only (get-proposal-count)
  (ok (var-get proposal-counter))
)

(define-read-only (get-festival (festival-id uint))
  (ok (map-get? festivals festival-id))
)

(define-read-only (get-festival-count)
  (ok (var-get festival-counter))
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (ok (map-get? votes {proposal-id: proposal-id, voter: voter}))
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
  (ok (is-some (map-get? votes {proposal-id: proposal-id, voter: voter})))
)

(define-read-only (get-festival-by-proposal (proposal-id uint))
  (ok (map-get? proposal-to-festival proposal-id))
)

(define-read-only (calculate-voting-result (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
    (let
      (
        (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
        (approval-threshold (/ total-votes u2))
      )
      (ok {
        votes-for: (get votes-for proposal),
        votes-against: (get votes-against proposal),
        total-votes: total-votes,
        approved: (> (get votes-for proposal) approval-threshold)
      })
    )
    err-not-found
  )
)

;; Public functions

;; Purchase governance tokens
(define-public (purchase-tokens (amount uint))
  (let
    (
      (cost (* amount token-price))
      (current-balance (default-to u0 (map-get? token-balances tx-sender)))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (try! (stx-transfer? cost tx-sender (as-contract tx-sender)))
    (var-set treasury-balance (+ (var-get treasury-balance) cost))
    (var-set total-token-supply (+ (var-get total-token-supply) amount))
    (map-set token-balances tx-sender (+ current-balance amount))
    (ok amount)
  )
)

;; Create a festival proposal
(define-public (create-proposal 
  (title (string-ascii 100))
  (description (string-ascii 500))
  (funding-amount uint)
  (voting-duration uint)
)
  (let
    (
      (proposer-balance (default-to u0 (map-get? token-balances tx-sender)))
      (proposal-id (+ (var-get proposal-counter) u1))
      (current-height stacks-block-height)
    )
    (asserts! (>= proposer-balance min-proposal-tokens) err-insufficient-tokens)
    (asserts! (> funding-amount u0) err-invalid-amount)
    (asserts! (> voting-duration u0) err-invalid-parameters)
    (asserts! (<= funding-amount (var-get treasury-balance)) err-insufficient-balance)
    
    (map-set proposals proposal-id {
      proposer: tx-sender,
      title: title,
      description: description,
      funding-amount: funding-amount,
      voting-start: current-height,
      voting-end: (+ current-height voting-duration),
      votes-for: u0,
      votes-against: u0,
      executed: false,
      approved: false,
      created-at: current-height
    })
    
    (var-set proposal-counter proposal-id)
    (ok proposal-id)
  )
)

;; Cast a vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let
    (
      (voter-balance (default-to u0 (map-get? token-balances tx-sender)))
      (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
      (current-height stacks-block-height)
    )
    (asserts! (> voter-balance u0) err-insufficient-tokens)
    (asserts! (>= current-height (get voting-start proposal)) err-voting-closed)
    (asserts! (<= current-height (get voting-end proposal)) err-voting-closed)
    (asserts! (is-none (map-get? votes {proposal-id: proposal-id, voter: tx-sender})) err-already-voted)
    
    ;; Record the vote
    (map-set votes 
      {proposal-id: proposal-id, voter: tx-sender}
      {vote-weight: voter-balance, vote-for: vote-for}
    )
    
    ;; Update vote tallies
    (if vote-for
      (map-set proposals proposal-id 
        (merge proposal {votes-for: (+ (get votes-for proposal) voter-balance)})
      )
      (map-set proposals proposal-id 
        (merge proposal {votes-against: (+ (get votes-against proposal) voter-balance)})
      )
    )
    
    (ok true)
  )
)

;; Finalize voting and determine outcome
(define-public (finalize-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
      (current-height stacks-block-height)
      (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
      (approval-threshold (/ total-votes u2))
      (is-approved (> (get votes-for proposal) approval-threshold))
    )
    (asserts! (> current-height (get voting-end proposal)) err-voting-not-ended)
    (asserts! (not (get executed proposal)) err-already-executed)
    
    (map-set proposals proposal-id 
      (merge proposal {approved: is-approved, executed: true})
    )
    
    (ok is-approved)
  )
)

;; Create festival from approved proposal
(define-public (create-festival
  (proposal-id uint)
  (name (string-ascii 100))
  (location (string-ascii 100))
  (date uint)
)
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
      (festival-id (+ (var-get festival-counter) u1))
    )
    (asserts! (get approved proposal) err-proposal-not-approved)
    (asserts! (get executed proposal) err-voting-not-ended)
    (asserts! (is-eq tx-sender (get proposer proposal)) err-unauthorized)
    (asserts! (is-none (map-get? proposal-to-festival proposal-id)) err-already-executed)
    
    ;; Allocate funds
    (asserts! (<= (get funding-amount proposal) (var-get treasury-balance)) err-insufficient-balance)
    (var-set treasury-balance (- (var-get treasury-balance) (get funding-amount proposal)))
    
    ;; Create festival record
    (map-set festivals festival-id {
      proposal-id: proposal-id,
      organizer: tx-sender,
      name: name,
      location: location,
      date: date,
      funding-allocated: (get funding-amount proposal),
      completed: false,
      verified: false
    })
    
    (map-set proposal-to-festival proposal-id festival-id)
    (var-set festival-counter festival-id)
    
    (ok festival-id)
  )
)

;; Mark festival as completed
(define-public (mark-festival-complete (festival-id uint))
  (let
    (
      (festival (unwrap! (map-get? festivals festival-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get organizer festival)) err-unauthorized)
    (asserts! (not (get completed festival)) err-already-executed)
    
    (map-set festivals festival-id 
      (merge festival {completed: true})
    )
    
    (ok true)
  )
)

;; Verify festival completion (owner only)
(define-public (verify-festival (festival-id uint))
  (let
    (
      (festival (unwrap! (map-get? festivals festival-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get completed festival) err-festival-not-approved)
    
    (map-set festivals festival-id 
      (merge festival {verified: true})
    )
    
    (ok true)
  )
)

;; Emergency withdrawal (owner only)
(define-public (emergency-withdraw (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= amount (var-get treasury-balance)) err-insufficient-balance)
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (var-set treasury-balance (- (var-get treasury-balance) amount))
    (ok amount)
  )
)

;; Donate to treasury
(define-public (donate-to-treasury (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    (ok amount)
  )
)

;; Transfer tokens between accounts
(define-public (transfer-tokens (amount uint) (recipient principal))
  (let
    (
      (sender-balance (default-to u0 (map-get? token-balances tx-sender)))
      (recipient-balance (default-to u0 (map-get? token-balances recipient)))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= sender-balance amount) err-insufficient-balance)
    
    (map-set token-balances tx-sender (- sender-balance amount))
    (map-set token-balances recipient (+ recipient-balance amount))
    
    (ok true)
  )
)

;; title: heritage-festival-core
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

