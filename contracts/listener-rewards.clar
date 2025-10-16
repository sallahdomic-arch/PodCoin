;; PodCoin Listener Rewards Contract
;; Manages listener support, rewards, and monetization features

;; Constants
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_NOT_FOUND (err u201))
(define-constant ERR_ALREADY_EXISTS (err u202))
(define-constant ERR_INVALID_INPUT (err u203))
(define-constant ERR_INSUFFICIENT_BALANCE (err u204))
(define-constant ERR_TRANSFER_FAILED (err u205))
(define-constant ERR_INSUFFICIENT_LOYALTY_POINTS (err u206))

;; Contract owner (deployer)
(define-constant CONTRACT_OWNER tx-sender)

;; Reward constants
(define-constant LOYALTY_POINTS_PER_STX u100) ;; 100 points per 1 STX donated
(define-constant PLATFORM_FEE_PERCENTAGE u5) ;; 5% platform fee
(define-constant BONUS_MULTIPLIER u2) ;; 2x bonus for early supporters
(define-constant MIN_SUPPORT_AMOUNT u100000) ;; Minimum 0.1 STX

;; Data Variables
(define-data-var total-platform-fees uint u0)
(define-data-var total-rewards-distributed uint u0)
(define-data-var loyalty-points-rate uint u100) ;; Points per STX
(define-data-var early-supporter-bonus-active bool true)

;; Data Maps

;; Listener accounts - tracks loyalty points and rewards
(define-map listener-accounts
  { listener: principal }
  {
    total-supported: uint,
    loyalty-points: uint,
    total-rewards-earned: uint,
    supporter-since: uint,
    support-count: uint,
    early-supporter: bool
  }
)

;; Support transactions - records all donations
(define-map support-transactions
  { transaction-id: uint }
  {
    supporter: principal,
    creator: principal,
    podcast-id: uint,
    amount: uint,
    platform-fee: uint,
    creator-amount: uint,
    loyalty-points-earned: uint,
    timestamp: uint,
    bonus-applied: bool
  }
)

;; Creator reward balances - tracks unclaimed rewards
(define-map creator-balances
  { creator: principal }
  {
    total-earned: uint,
    available-balance: uint,
    total-withdrawn: uint,
    supporter-count: uint,
    last-reward-claim: uint
  }
)

;; Loyalty rewards catalog - what can be redeemed
(define-map loyalty-rewards
  { reward-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    points-cost: uint,
    active: bool,
    creator: principal,
    podcast-id: uint,
    max-redemptions: uint,
    current-redemptions: uint
  }
)

;; Redeemed rewards - tracks what listeners have claimed
(define-map redeemed-rewards
  { listener: principal, reward-id: uint }
  {
    redeemed-at: uint,
    points-spent: uint
  }
)

;; Support milestones - bonus rewards for reaching support goals
(define-map support-milestones
  { milestone-id: uint }
  {
    creator: principal,
    podcast-id: uint,
    target-amount: uint,
    current-amount: uint,
    bonus-points: uint,
    completed: bool,
    completion-date: uint
  }
)

;; Counter for transaction IDs
(define-data-var next-transaction-id uint u1)
(define-data-var next-reward-id uint u1)
(define-data-var next-milestone-id uint u1)

;; Public Functions

;; Support a podcast creator with STX
(define-public (support-creator 
  (creator principal)
  (podcast-id uint)
  (amount uint))
  (let
    (
      (supporter tx-sender)
      (transaction-id (var-get next-transaction-id))
      (current-block-height stacks-block-height)
      (platform-fee (/ (* amount PLATFORM_FEE_PERCENTAGE) u100))
      (creator-amount (- amount platform-fee))
    )
    ;; Validate inputs
    (asserts! (>= amount MIN_SUPPORT_AMOUNT) ERR_INVALID_INPUT)
    (asserts! (not (is-eq supporter creator)) ERR_INVALID_INPUT)
    
    ;; Calculate loyalty points
    (let
      (
        (base-points (/ (* amount (var-get loyalty-points-rate)) u1000000)) ;; Convert from microSTX
        (is-early-supporter (and (var-get early-supporter-bonus-active)
                                (< (get support-count 
                                    (default-to { total-supported: u0, loyalty-points: u0, 
                                                 total-rewards-earned: u0, supporter-since: u0, 
                                                 support-count: u0, early-supporter: false }
                                     (map-get? listener-accounts { listener: supporter }))) u5)))
        (bonus-points (if is-early-supporter (* base-points BONUS_MULTIPLIER) u0))
        (total-points (+ base-points bonus-points))
      )
      
      ;; Transfer STX to creator
      (try! (stx-transfer? creator-amount supporter creator))
      
      ;; Transfer platform fee
      (try! (stx-transfer? platform-fee supporter CONTRACT_OWNER))
      
      ;; Update platform fees
      (var-set total-platform-fees (+ (var-get total-platform-fees) platform-fee))
      
      ;; Record support transaction
      (map-set support-transactions
        { transaction-id: transaction-id }
        {
          supporter: supporter,
          creator: creator,
          podcast-id: podcast-id,
          amount: amount,
          platform-fee: platform-fee,
          creator-amount: creator-amount,
          loyalty-points-earned: total-points,
          timestamp: current-block-height,
          bonus-applied: is-early-supporter
        }
      )
      
      ;; Update listener account
      (let
        (
          (existing-account (default-to 
                            { total-supported: u0, loyalty-points: u0, 
                              total-rewards-earned: u0, supporter-since: current-block-height, 
                              support-count: u0, early-supporter: false }
                            (map-get? listener-accounts { listener: supporter })))
        )
        (map-set listener-accounts
          { listener: supporter }
          {
            total-supported: (+ (get total-supported existing-account) amount),
            loyalty-points: (+ (get loyalty-points existing-account) total-points),
            total-rewards-earned: (get total-rewards-earned existing-account),
            supporter-since: (get supporter-since existing-account),
            support-count: (+ (get support-count existing-account) u1),
            early-supporter: (or (get early-supporter existing-account) is-early-supporter)
          }
        )
      )
      
      ;; Update creator balance
      (let
        (
          (existing-balance (default-to 
                            { total-earned: u0, available-balance: u0, 
                              total-withdrawn: u0, supporter-count: u0, 
                              last-reward-claim: u0 }
                            (map-get? creator-balances { creator: creator })))
        )
        (map-set creator-balances
          { creator: creator }
          {
            total-earned: (+ (get total-earned existing-balance) creator-amount),
            available-balance: (+ (get available-balance existing-balance) creator-amount),
            total-withdrawn: (get total-withdrawn existing-balance),
            supporter-count: (+ (get supporter-count existing-balance) u1),
            last-reward-claim: (get last-reward-claim existing-balance)
          }
        )
      )
      
      ;; Increment transaction counter
      (var-set next-transaction-id (+ transaction-id u1))
      
      (ok {
        transaction-id: transaction-id,
        points-earned: total-points,
        bonus-applied: is-early-supporter
      })
    )
  )
)

;; Creators can withdraw their earned rewards
(define-public (claim-rewards)
  (let
    (
      (creator tx-sender)
      (current-block-height stacks-block-height)
    )
    ;; Check creator balance
    (match (map-get? creator-balances { creator: creator })
      balance-data
      (let
        (
          (available-amount (get available-balance balance-data))
        )
        ;; Ensure there are rewards to claim
        (asserts! (> available-amount u0) ERR_INSUFFICIENT_BALANCE)
        
        ;; Transfer rewards to creator (already received during support)
        ;; Update balance record
        (map-set creator-balances
          { creator: creator }
          (merge balance-data {
            available-balance: u0,
            total-withdrawn: (+ (get total-withdrawn balance-data) available-amount),
            last-reward-claim: current-block-height
          })
        )
        
        ;; Update total distributed
        (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) available-amount))
        
        (ok available-amount)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Create a loyalty reward that listeners can redeem
(define-public (create-loyalty-reward
  (name (string-ascii 100))
  (description (string-ascii 500))
  (points-cost uint)
  (podcast-id uint)
  (max-redemptions uint))
  (let
    (
      (creator tx-sender)
      (reward-id (var-get next-reward-id))
    )
    ;; Validate inputs
    (asserts! (> (len name) u0) ERR_INVALID_INPUT)
    (asserts! (> (len description) u0) ERR_INVALID_INPUT)
    (asserts! (> points-cost u0) ERR_INVALID_INPUT)
    (asserts! (> max-redemptions u0) ERR_INVALID_INPUT)
    
    ;; Create reward
    (map-set loyalty-rewards
      { reward-id: reward-id }
      {
        name: name,
        description: description,
        points-cost: points-cost,
        active: true,
        creator: creator,
        podcast-id: podcast-id,
        max-redemptions: max-redemptions,
        current-redemptions: u0
      }
    )
    
    ;; Increment reward ID
    (var-set next-reward-id (+ reward-id u1))
    
    (ok reward-id)
  )
)

;; Redeem loyalty points for rewards
(define-public (redeem-loyalty-reward (reward-id uint))
  (let
    (
      (listener tx-sender)
      (current-block-height stacks-block-height)
    )
    ;; Check if reward exists and is active
    (match (map-get? loyalty-rewards { reward-id: reward-id })
      reward-data
      (let
        (
          (points-cost (get points-cost reward-data))
          (max-redemptions (get max-redemptions reward-data))
          (current-redemptions (get current-redemptions reward-data))
        )
        ;; Validate reward availability
        (asserts! (get active reward-data) ERR_INVALID_INPUT)
        (asserts! (< current-redemptions max-redemptions) ERR_INSUFFICIENT_BALANCE)
        
        ;; Check if listener hasn't already redeemed this reward
        (asserts! (is-none (map-get? redeemed-rewards { listener: listener, reward-id: reward-id }))
                 ERR_ALREADY_EXISTS)
        
        ;; Check listener loyalty points
        (match (map-get? listener-accounts { listener: listener })
          account-data
          (let
            (
              (current-points (get loyalty-points account-data))
            )
            ;; Ensure sufficient points
            (asserts! (>= current-points points-cost) ERR_INSUFFICIENT_LOYALTY_POINTS)
            
            ;; Deduct points
            (map-set listener-accounts
              { listener: listener }
              (merge account-data {
                loyalty-points: (- current-points points-cost)
              })
            )
            
            ;; Record redemption
            (map-set redeemed-rewards
              { listener: listener, reward-id: reward-id }
              {
                redeemed-at: current-block-height,
                points-spent: points-cost
              }
            )
            
            ;; Update reward redemption count
            (map-set loyalty-rewards
              { reward-id: reward-id }
              (merge reward-data {
                current-redemptions: (+ current-redemptions u1)
              })
            )
            
            (ok true)
          )
          ERR_NOT_FOUND
        )
      )
      ERR_NOT_FOUND
    )
  )
)

;; Admin function to distribute bonus rewards
(define-public (distribute-bonus-rewards (recipients (list 20 principal)) (amounts (list 20 uint)))
  (begin
    ;; Only contract owner can distribute bonus rewards
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    ;; This would distribute rewards to multiple recipients
    ;; Simplified implementation for demo purposes
    (ok true)
  )
)

;; Read-only functions

;; Get listener account information
(define-read-only (get-listener-account (listener principal))
  (map-get? listener-accounts { listener: listener })
)

;; Get creator balance information
(define-read-only (get-creator-balance (creator principal))
  (map-get? creator-balances { creator: creator })
)

;; Get support transaction details
(define-read-only (get-support-transaction (transaction-id uint))
  (map-get? support-transactions { transaction-id: transaction-id })
)

;; Get loyalty reward information
(define-read-only (get-loyalty-reward (reward-id uint))
  (map-get? loyalty-rewards { reward-id: reward-id })
)

;; Check if listener has redeemed a specific reward
(define-read-only (has-redeemed-reward (listener principal) (reward-id uint))
  (is-some (map-get? redeemed-rewards { listener: listener, reward-id: reward-id }))
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-platform-fees: (var-get total-platform-fees),
    total-rewards-distributed: (var-get total-rewards-distributed),
    loyalty-points-rate: (var-get loyalty-points-rate),
    early-supporter-bonus-active: (var-get early-supporter-bonus-active)
  }
)

;; Get loyalty points balance for a listener
(define-read-only (get-loyalty-points (listener principal))
  (default-to u0 
             (get loyalty-points 
                  (map-get? listener-accounts { listener: listener })))
)

;; Check minimum support amount
(define-read-only (get-min-support-amount)
  MIN_SUPPORT_AMOUNT
)

;; Get platform fee percentage
(define-read-only (get-platform-fee-percentage)
  PLATFORM_FEE_PERCENTAGE
)

;; Get next transaction ID
(define-read-only (get-next-transaction-id)
  (var-get next-transaction-id)
)

;; title: listener-rewards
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

