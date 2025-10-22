;; Fishermen ID Registry Smart Contract
;; A comprehensive system for managing fishermen identity tokens and fishing rights

;; ===== CONSTANTS =====

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-REGISTERED (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-INVALID-INPUT (err u103))
(define-constant ERR-EXPIRED-LICENSE (err u104))
(define-constant ERR-SUSPENDED (err u105))
(define-constant ERR-INVALID-REPUTATION (err u106))
(define-constant ERR-INVALID-LOCATION (err u107))
(define-constant ERR-LICENSE-ACTIVE (err u108))

;; System constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MIN-REPUTATION u0)
(define-constant MAX-REPUTATION u100)
(define-constant LICENSE-DURATION u525600) ;; blocks for ~1 year
(define-constant SUSPENSION-PERIOD u52560) ;; blocks for ~100 days

;; ===== DATA MAPS AND VARIABLES =====

;; Counter for unique fisherman IDs
(define-data-var fisherman-id-counter uint u0)

;; Admin registry
(define-map admins principal bool)

;; Fisherman profiles
(define-map fishermen-profiles
  uint
  {
    owner: principal,
    name: (string-ascii 64),
    location: (string-ascii 64),
    registration-height: uint,
    reputation: uint,
    is-active: bool,
    suspension-end: (optional uint)
  }
)

;; ID tokens with license information
(define-map id-tokens
  uint
  {
    fisherman-id: uint,
    license-type: (string-ascii 32),
    issue-height: uint,
    expiry-height: uint,
    fishing-zones: (list 5 (string-ascii 32)),
    is-valid: bool
  }
)

;; Map principal to fisherman ID for quick lookups
(define-map principal-to-id principal uint)

;; License renewal history
(define-map license-renewals
  uint
  {
    renewal-count: uint,
    last-renewal: uint,
    total-renewals: uint
  }
)

;; Violation records
(define-map violations-record
  uint
  {
    violation-count: uint,
    last-violation: uint,
    total-violations: uint
  }
)

;; Geographic location registry
(define-map fishing-locations
  (string-ascii 32)
  {
    is-active: bool,
    max-fishermen: uint,
    current-count: uint
  }
)

;; ===== PRIVATE FUNCTIONS =====

;; Check if caller is admin
(define-private (is-admin (caller principal))
  (default-to false (map-get? admins caller))
)

;; Check if caller is contract owner
(define-private (is-contract-owner (caller principal))
  (is-eq caller CONTRACT-OWNER)
)

;; Generate next fisherman ID
(define-private (get-next-id)
  (begin
    (var-set fisherman-id-counter (+ (var-get fisherman-id-counter) u1))
    (var-get fisherman-id-counter)
  )
)

;; Validate reputation score
(define-private (is-valid-reputation (reputation uint))
  (and (>= reputation MIN-REPUTATION) (<= reputation MAX-REPUTATION))
)

;; Check if license is expired
(define-private (is-license-expired (expiry-height uint))
  (> stacks-block-height expiry-height)
)

;; Check if fisherman is suspended
(define-private (is-fisherman-suspended (fisherman-id uint))
  (match (map-get? fishermen-profiles fisherman-id)
    profile
      (match (get suspension-end profile)
        suspension-end (> suspension-end stacks-block-height)
        false
      )
    false
  )
)

;; Validate fishing zone
(define-private (is-valid-zone (zone (string-ascii 32)))
  (match (map-get? fishing-locations zone)
    location (get is-active location)
    false
  )
)

;; ===== PUBLIC FUNCTIONS =====

;; Initialize contract with owner as first admin
(define-public (initialize)
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (map-set admins CONTRACT-OWNER true)
    (ok "Contract initialized successfully")
  )
)

;; Add admin (only owner or existing admin can add new admins)
(define-public (add-admin (new-admin principal))
  (begin
    (asserts! (or (is-contract-owner tx-sender) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    (map-set admins new-admin true)
    (ok "Admin added successfully")
  )
)

;; Remove admin (only owner can remove admins)
(define-public (remove-admin (admin-to-remove principal))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq admin-to-remove CONTRACT-OWNER)) ERR-INVALID-INPUT)
    (map-delete admins admin-to-remove)
    (ok "Admin removed successfully")
  )
)

;; Register a new fishing location
(define-public (register-location (zone (string-ascii 32)) (max-fishermen uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> max-fishermen u0) ERR-INVALID-INPUT)
    (map-set fishing-locations zone {
      is-active: true,
      max-fishermen: max-fishermen,
      current-count: u0
    })
    (ok "Fishing location registered successfully")
  )
)

;; Register a new fisherman
(define-public (register-fisherman (fisherman principal) (name (string-ascii 64)) (location (string-ascii 64)))
  (let
    (
      (new-id (get-next-id))
    )
    (begin
      (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
      (asserts! (is-none (map-get? principal-to-id fisherman)) ERR-ALREADY-REGISTERED)
      (asserts! (> (len name) u0) ERR-INVALID-INPUT)
      (asserts! (> (len location) u0) ERR-INVALID-INPUT)
      
      ;; Create fisherman profile
      (map-set fishermen-profiles new-id {
        owner: fisherman,
        name: name,
        location: location,
        registration-height: stacks-block-height,
        reputation: u50, ;; Start with neutral reputation
        is-active: true,
        suspension-end: none
      })
      
      ;; Map principal to ID
      (map-set principal-to-id fisherman new-id)
      
      ;; Initialize violation record
      (map-set violations-record new-id {
        violation-count: u0,
        last-violation: u0,
        total-violations: u0
      })
      
      ;; Initialize renewal record
      (map-set license-renewals new-id {
        renewal-count: u0,
        last-renewal: stacks-block-height,
        total-renewals: u0
      })
      
      (ok new-id)
    )
  )
)

;; Issue ID token with fishing license
(define-public (issue-id-token 
                (fisherman-id uint) 
                (license-type (string-ascii 32)) 
                (fishing-zones (list 5 (string-ascii 32))))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (map-get? fishermen-profiles fisherman-id)) ERR-NOT-FOUND)
    (asserts! (not (is-fisherman-suspended fisherman-id)) ERR-SUSPENDED)
    (asserts! (> (len license-type) u0) ERR-INVALID-INPUT)
    
    ;; Validate all fishing zones
    (asserts! (is-eq (len (filter is-valid-zone fishing-zones)) (len fishing-zones)) ERR-INVALID-LOCATION)
    
    ;; Create ID token
    (map-set id-tokens fisherman-id {
      fisherman-id: fisherman-id,
      license-type: license-type,
      issue-height: stacks-block-height,
      expiry-height: (+ stacks-block-height LICENSE-DURATION),
      fishing-zones: fishing-zones,
      is-valid: true
    })
    
    (ok "ID token issued successfully")
  )
)

;; Verify fisherman ID and return status
(define-public (verify-fisherman-id (fisherman-id uint))
  (match (map-get? fishermen-profiles fisherman-id)
    profile
      (match (map-get? id-tokens fisherman-id)
        token
          (ok {
            is-valid: (and 
              (get is-active profile)
              (get is-valid token)
              (not (is-license-expired (get expiry-height token)))
              (not (is-fisherman-suspended fisherman-id))
            ),
            fisherman-name: (get name profile),
            license-type: (get license-type token),
            expiry-height: (get expiry-height token),
            reputation: (get reputation profile)
          })
        ERR-NOT-FOUND
      )
    ERR-NOT-FOUND
  )
)

;; Check specific fishing rights for a zone
(define-public (check-fishing-rights (fisherman-id uint) (zone (string-ascii 32)))
  (match (map-get? id-tokens fisherman-id)
    token
      (if (and 
            (get is-valid token)
            (not (is-license-expired (get expiry-height token)))
            (not (is-fisherman-suspended fisherman-id))
            (is-some (index-of (get fishing-zones token) zone))
          )
        (ok true)
        (ok false)
      )
    (ok false)
  )
)

;; Update fisherman information
(define-public (update-fisherman-info (fisherman-id uint) (name (string-ascii 64)) (location (string-ascii 64)))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len location) u0) ERR-INVALID-INPUT)
    
    (match (map-get? fishermen-profiles fisherman-id)
      profile
        (begin
          (map-set fishermen-profiles fisherman-id 
            (merge profile {
              name: name,
              location: location
            })
          )
          (ok "Fisherman information updated")
        )
      ERR-NOT-FOUND
    )
  )
)

;; Update reputation score
(define-public (update-reputation (fisherman-id uint) (new-reputation uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-reputation new-reputation) ERR-INVALID-REPUTATION)
    
    (match (map-get? fishermen-profiles fisherman-id)
      profile
        (begin
          (map-set fishermen-profiles fisherman-id 
            (merge profile { reputation: new-reputation })
          )
          (ok "Reputation updated successfully")
        )
      ERR-NOT-FOUND
    )
  )
)

;; Suspend fisherman
(define-public (suspend-fisherman (fisherman-id uint) (reason (string-ascii 128)))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> (len reason) u0) ERR-INVALID-INPUT)
    
    (match (map-get? fishermen-profiles fisherman-id)
      profile
        (begin
          (map-set fishermen-profiles fisherman-id 
            (merge profile { 
              suspension-end: (some (+ stacks-block-height SUSPENSION-PERIOD))
            })
          )
          
          ;; Update violation record
          (match (map-get? violations-record fisherman-id)
            violations
              (map-set violations-record fisherman-id {
                violation-count: (+ (get violation-count violations) u1),
                last-violation: stacks-block-height,
                total-violations: (+ (get total-violations violations) u1)
              })
            false
          )
          
          (ok "Fisherman suspended successfully")
        )
      ERR-NOT-FOUND
    )
  )
)

;; Reinstate fisherman
(define-public (reinstate-fisherman (fisherman-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    
    (match (map-get? fishermen-profiles fisherman-id)
      profile
        (begin
          (map-set fishermen-profiles fisherman-id 
            (merge profile { suspension-end: none })
          )
          (ok "Fisherman reinstated successfully")
        )
      ERR-NOT-FOUND
    )
  )
)

;; Renew license
(define-public (renew-license (fisherman-id uint))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-fisherman-suspended fisherman-id)) ERR-SUSPENDED)
    
    (match (map-get? id-tokens fisherman-id)
      token
        (begin
          ;; Update token with new expiry
          (map-set id-tokens fisherman-id 
            (merge token { 
              expiry-height: (+ stacks-block-height LICENSE-DURATION),
              is-valid: true
            })
          )
          
          ;; Update renewal record
          (match (map-get? license-renewals fisherman-id)
            renewals
              (map-set license-renewals fisherman-id {
                renewal-count: (+ (get renewal-count renewals) u1),
                last-renewal: stacks-block-height,
                total-renewals: (+ (get total-renewals renewals) u1)
              })
            false
          )
          
          (ok "License renewed successfully")
        )
      ERR-NOT-FOUND
    )
  )
)

;; ===== READ-ONLY FUNCTIONS =====

;; Get fisherman details
(define-read-only (get-fisherman-details (fisherman-id uint))
  (map-get? fishermen-profiles fisherman-id)
)

;; Get license status
(define-read-only (get-license-status (fisherman-id uint))
  (map-get? id-tokens fisherman-id)
)

;; Get fisherman ID by principal
(define-read-only (get-fisherman-id (fisherman principal))
  (map-get? principal-to-id fisherman)
)

;; Check if user is admin
(define-read-only (check-admin (user principal))
  (is-admin user)
)

;; Get violation record
(define-read-only (get-violations (fisherman-id uint))
  (map-get? violations-record fisherman-id)
)

;; Get renewal history
(define-read-only (get-renewal-history (fisherman-id uint))
  (map-get? license-renewals fisherman-id)
)

;; Get location info
(define-read-only (get-location-info (zone (string-ascii 32)))
  (map-get? fishing-locations zone)
)

;; Get total registered fishermen
(define-read-only (get-total-fishermen)
  (var-get fisherman-id-counter)
)
