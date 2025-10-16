;; PodCoin Podcast Token Contract
;; Manages podcast registration, episodes, and creator verification

;; Constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_INPUT (err u103))
(define-constant ERR_INSUFFICIENT_BALANCE (err u104))
(define-constant ERR_TRANSFER_FAILED (err u105))

;; Contract owner (deployer)
(define-constant CONTRACT_OWNER tx-sender)

;; Data Variables
(define-data-var next-podcast-id uint u1)
(define-data-var next-episode-id uint u1)
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee

;; Data Maps
;; Podcast registry - maps podcast ID to podcast data
(define-map podcasts 
  { podcast-id: uint }
  {
    creator: principal,
    name: (string-ascii 100),
    description: (string-utf8 500),
    website-url: (string-ascii 200),
    category: (string-ascii 50),
    verified: bool,
    created-at: uint,
    total-episodes: uint,
    total-supporters: uint,
    total-earned: uint
  }
)

;; Episode registry - maps episode ID to episode data
(define-map episodes
  { episode-id: uint }
  {
    podcast-id: uint,
    title: (string-ascii 200),
    description: (string-utf8 1000),
    premium-price: uint,
    created-at: uint,
    listen-count: uint
  }
)

;; Creator ownership - maps creator address to their podcast IDs
(define-map creator-podcasts
  { creator: principal }
  { podcast-ids: (list 50 uint) }
)

;; Podcast name registry - prevents duplicate names
(define-map podcast-names
  { name: (string-ascii 100) }
  { podcast-id: uint }
)

;; Creator verification status
(define-map verified-creators
  { creator: principal }
  { verified-at: uint, verified-by: principal }
)

;; Premium episode access - tracks who has purchased premium episodes
(define-map premium-access
  { listener: principal, episode-id: uint }
  { purchased-at: uint, amount-paid: uint }
)

;; Public Functions

;; Register a new podcast
(define-public (register-podcast 
  (name (string-ascii 100))
  (description (string-utf8 500))
  (website-url (string-ascii 200))
  (category (string-ascii 50)))
  (let
    (
      (podcast-id (var-get next-podcast-id))
      (creator tx-sender)
      (current-block-height stacks-block-height)
    )
    ;; Validate inputs
    (asserts! (> (len name) u0) ERR_INVALID_INPUT)
    (asserts! (> (len description) u0) ERR_INVALID_INPUT)
    (asserts! (> (len category) u0) ERR_INVALID_INPUT)
    
    ;; Check if podcast name already exists
    (asserts! (is-none (map-get? podcast-names { name: name })) ERR_ALREADY_EXISTS)
    
    ;; Create podcast record
    (map-set podcasts
      { podcast-id: podcast-id }
      {
        creator: creator,
        name: name,
        description: description,
        website-url: website-url,
        category: category,
        verified: false,
        created-at: current-block-height,
        total-episodes: u0,
        total-supporters: u0,
        total-earned: u0
      }
    )
    
    ;; Register podcast name
    (map-set podcast-names
      { name: name }
      { podcast-id: podcast-id }
    )
    
    ;; Update creator's podcast list
    (let
      (
        (existing-podcasts (default-to { podcast-ids: (list) } 
                          (map-get? creator-podcasts { creator: creator })))
        (updated-list (unwrap! (as-max-len? 
                       (append (get podcast-ids existing-podcasts) podcast-id) u50) 
                       ERR_INVALID_INPUT))
      )
      (map-set creator-podcasts
        { creator: creator }
        { podcast-ids: updated-list }
      )
    )
    
    ;; Increment podcast ID counter
    (var-set next-podcast-id (+ podcast-id u1))
    
    (ok podcast-id)
  )
)

;; Publish a new episode
(define-public (publish-episode
  (podcast-id uint)
  (title (string-ascii 200))
  (description (string-utf8 1000))
  (premium-price uint))
  (let
    (
      (episode-id (var-get next-episode-id))
      (creator tx-sender)
      (current-block-height stacks-block-height)
    )
    ;; Validate inputs
    (asserts! (> (len title) u0) ERR_INVALID_INPUT)
    (asserts! (> (len description) u0) ERR_INVALID_INPUT)
    
    ;; Check if podcast exists and caller is the creator
    (match (map-get? podcasts { podcast-id: podcast-id })
      podcast-data
      (begin
        (asserts! (is-eq creator (get creator podcast-data)) ERR_UNAUTHORIZED)
        
        ;; Create episode record
        (map-set episodes
          { episode-id: episode-id }
          {
            podcast-id: podcast-id,
            title: title,
            description: description,
            premium-price: premium-price,
            created-at: current-block-height,
            listen-count: u0
          }
        )
        
        ;; Update podcast episode count
        (map-set podcasts
          { podcast-id: podcast-id }
          (merge podcast-data { total-episodes: (+ (get total-episodes podcast-data) u1) })
        )
        
        ;; Increment episode ID counter
        (var-set next-episode-id (+ episode-id u1))
        
        (ok episode-id)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Update podcast information
(define-public (update-podcast-info
  (podcast-id uint)
  (new-description (string-utf8 500))
  (new-website-url (string-ascii 200))
  (new-category (string-ascii 50)))
  (let
    (
      (creator tx-sender)
    )
    ;; Validate inputs
    (asserts! (> (len new-description) u0) ERR_INVALID_INPUT)
    (asserts! (> (len new-category) u0) ERR_INVALID_INPUT)
    
    ;; Check if podcast exists and caller is the creator
    (match (map-get? podcasts { podcast-id: podcast-id })
      podcast-data
      (begin
        (asserts! (is-eq creator (get creator podcast-data)) ERR_UNAUTHORIZED)
        
        ;; Update podcast information
        (map-set podcasts
          { podcast-id: podcast-id }
          (merge podcast-data {
            description: new-description,
            website-url: new-website-url,
            category: new-category
          })
        )
        
        (ok true)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Transfer podcast ownership
(define-public (transfer-ownership
  (podcast-id uint)
  (new-owner principal))
  (let
    (
      (creator tx-sender)
    )
    ;; Check if podcast exists and caller is the creator
    (match (map-get? podcasts { podcast-id: podcast-id })
      podcast-data
      (begin
        (asserts! (is-eq creator (get creator podcast-data)) ERR_UNAUTHORIZED)
        
        ;; Update podcast creator
        (map-set podcasts
          { podcast-id: podcast-id }
          (merge podcast-data { creator: new-owner })
        )
        
        ;; Remove from old creator's list and add to new creator's list
        ;; This is a simplified version - in production, you'd want more robust list management
        
        (ok true)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Admin function to verify a creator
(define-public (verify-creator (creator-to-verify principal))
  (begin
    ;; Only contract owner can verify creators
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    ;; Add to verified creators
    (map-set verified-creators
      { creator: creator-to-verify }
      { verified-at: stacks-block-height, verified-by: tx-sender }
    )
    
    ;; Update all podcasts by this creator to verified status
    (match (map-get? creator-podcasts { creator: creator-to-verify })
      creator-data
      (begin
        ;; This would require iterating through the list - simplified for demo
        (ok true)
      )
      (ok true)
    )
  )
)

;; Purchase access to premium episode
(define-public (purchase-premium-access (episode-id uint))
  (let
    (
      (buyer tx-sender)
      (current-block-height stacks-block-height)
    )
    ;; Check if episode exists
    (match (map-get? episodes { episode-id: episode-id })
      episode-data
      (let
        (
          (premium-price (get premium-price episode-data))
          (podcast-id (get podcast-id episode-data))
        )
        ;; Check if episode is premium (price > 0)
        (asserts! (> premium-price u0) ERR_INVALID_INPUT)
        
        ;; Check if user hasn't already purchased access
        (asserts! (is-none (map-get? premium-access { listener: buyer, episode-id: episode-id })) 
                 ERR_ALREADY_EXISTS)
        
        ;; Get podcast creator for payment
        (match (map-get? podcasts { podcast-id: podcast-id })
          podcast-data
          (let
            (
              (creator (get creator podcast-data))
              (platform-fee (/ (* premium-price (var-get platform-fee-percentage)) u100))
              (creator-amount (- premium-price platform-fee))
            )
            ;; Transfer payment to creator
            (try! (stx-transfer? creator-amount buyer creator))
            
            ;; Transfer platform fee to contract owner
            (try! (stx-transfer? platform-fee buyer CONTRACT_OWNER))
            
            ;; Grant access
            (map-set premium-access
              { listener: buyer, episode-id: episode-id }
              { purchased-at: current-block-height, amount-paid: premium-price }
            )
            
            ;; Update podcast earnings
            (map-set podcasts
              { podcast-id: podcast-id }
              (merge podcast-data { 
                total-earned: (+ (get total-earned podcast-data) creator-amount) 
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

;; Read-only functions

;; Get podcast information
(define-read-only (get-podcast (podcast-id uint))
  (map-get? podcasts { podcast-id: podcast-id })
)

;; Get episode information
(define-read-only (get-episode (episode-id uint))
  (map-get? episodes { episode-id: episode-id })
)

;; Get creator's podcasts
(define-read-only (get-creator-podcasts (creator principal))
  (map-get? creator-podcasts { creator: creator })
)

;; Check if creator is verified
(define-read-only (is-creator-verified (creator principal))
  (is-some (map-get? verified-creators { creator: creator }))
)

;; Check premium access
(define-read-only (has-premium-access (listener principal) (episode-id uint))
  (is-some (map-get? premium-access { listener: listener, episode-id: episode-id }))
)

;; Get platform fee percentage
(define-read-only (get-platform-fee)
  (var-get platform-fee-percentage)
)

;; Get next podcast ID
(define-read-only (get-next-podcast-id)
  (var-get next-podcast-id)
)

;; Get next episode ID
(define-read-only (get-next-episode-id)
  (var-get next-episode-id)
)

;; title: podcast-token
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

