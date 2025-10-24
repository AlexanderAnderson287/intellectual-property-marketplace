;; IP Ledger Contract
;; Manages intellectual property registration, licensing, and ownership tracking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-params (err u104))
(define-constant err-expired (err u105))
(define-constant err-not-transferable (err u106))

;; Data Variables
(define-data-var ip-nonce uint u0)
(define-data-var license-nonce uint u0)

;; IP Types
(define-constant ip-type-patent u1)
(define-constant ip-type-trademark u2)
(define-constant ip-type-copyright u3)
(define-constant ip-type-trade-secret u4)

;; Data Maps
(define-map ip-registry
  uint
  {
    owner: principal,
    ip-type: uint,
    title: (string-ascii 256),
    description: (string-utf8 512),
    registration-number: (string-ascii 128),
    priority-date: uint,
    registration-date: uint,
    expiry-date: (optional uint),
    verified: bool,
    active: bool
  }
)

(define-map ip-ownership-shares
  { ip-id: uint, owner: principal }
  { share-percentage: uint }
)

(define-map ip-metadata
  uint
  {
    creator: (string-utf8 256),
    jurisdiction: (string-ascii 64),
    patent-class: (optional (string-ascii 32)),
    trademark-class: (optional (string-ascii 32)),
    content-hash: (string-ascii 64)
  }
)

(define-map licenses
  uint
  {
    ip-id: uint,
    licensor: principal,
    licensee: principal,
    license-type: uint,
    start-date: uint,
    end-date: uint,
    territory: (string-ascii 128),
    exclusive: bool,
    sublicense-allowed: bool,
    royalty-rate: uint,
    active: bool
  }
)

(define-map ownership-history
  { ip-id: uint, sequence: uint }
  {
    previous-owner: principal,
    new-owner: principal,
    transfer-date: uint,
    transfer-type: (string-ascii 32)
  }
)

(define-map ip-portfolios
  { owner: principal, portfolio-id: uint }
  { ip-ids: (list 100 uint), name: (string-utf8 128) }
)

;; Read-only functions
(define-read-only (get-ip-details (ip-id uint))
  (map-get? ip-registry ip-id)
)

(define-read-only (get-ip-metadata (ip-id uint))
  (map-get? ip-metadata ip-id)
)

(define-read-only (get-license (license-id uint))
  (map-get? licenses license-id)
)

(define-read-only (get-ownership-share (ip-id uint) (owner principal))
  (default-to 
    { share-percentage: u0 }
    (map-get? ip-ownership-shares { ip-id: ip-id, owner: owner })
  )
)

(define-read-only (get-ownership-history (ip-id uint) (sequence uint))
  (map-get? ownership-history { ip-id: ip-id, sequence: sequence })
)

(define-read-only (is-ip-owner (ip-id uint) (user principal))
  (match (map-get? ip-registry ip-id)
    ip-data (is-eq (get owner ip-data) user)
    false
  )
)

(define-read-only (is-license-valid (license-id uint) (current-block uint))
  (match (map-get? licenses license-id)
    license
      (and 
        (get active license)
        (>= current-block (get start-date license))
        (<= current-block (get end-date license))
      )
    false
  )
)

(define-read-only (get-current-ip-nonce)
  (var-get ip-nonce)
)

(define-read-only (get-current-license-nonce)
  (var-get license-nonce)
)

;; Public functions
(define-public (register-ip 
  (ip-type uint)
  (title (string-ascii 256))
  (description (string-utf8 512))
  (registration-number (string-ascii 128))
  (priority-date uint)
  (expiry-date (optional uint))
  (content-hash (string-ascii 64))
  (creator (string-utf8 256))
  (jurisdiction (string-ascii 64))
)
  (let
    (
      (ip-id (+ (var-get ip-nonce) u1))
    )
    (asserts! (or 
      (is-eq ip-type ip-type-patent)
      (is-eq ip-type ip-type-trademark)
      (is-eq ip-type ip-type-copyright)
      (is-eq ip-type ip-type-trade-secret)
    ) err-invalid-params)
    
    (map-set ip-registry ip-id {
      owner: tx-sender,
      ip-type: ip-type,
      title: title,
      description: description,
      registration-number: registration-number,
      priority-date: priority-date,
      registration-date: stacks-block-height,
      expiry-date: expiry-date,
      verified: false,
      active: true
    })
    
    (map-set ip-metadata ip-id {
      creator: creator,
      jurisdiction: jurisdiction,
      patent-class: none,
      trademark-class: none,
      content-hash: content-hash
    })
    
    (map-set ip-ownership-shares 
      { ip-id: ip-id, owner: tx-sender }
      { share-percentage: u100 }
    )
    
    (var-set ip-nonce ip-id)
    (ok ip-id)
  )
)

(define-public (create-license
  (ip-id uint)
  (licensee principal)
  (license-type uint)
  (duration uint)
  (territory (string-ascii 128))
  (exclusive bool)
  (sublicense-allowed bool)
  (royalty-rate uint)
)
  (let
    (
      (license-id (+ (var-get license-nonce) u1))
      (ip-data (unwrap! (map-get? ip-registry ip-id) err-not-found))
    )
    (asserts! (is-eq (get owner ip-data) tx-sender) err-unauthorized)
    (asserts! (get active ip-data) err-invalid-params)
    (asserts! (<= royalty-rate u10000) err-invalid-params)
    
    (map-set licenses license-id {
      ip-id: ip-id,
      licensor: tx-sender,
      licensee: licensee,
      license-type: license-type,
      start-date: stacks-block-height,
      end-date: (+ stacks-block-height duration),
      territory: territory,
      exclusive: exclusive,
      sublicense-allowed: sublicense-allowed,
      royalty-rate: royalty-rate,
      active: true
    })
    
    (var-set license-nonce license-id)
    (ok license-id)
  )
)

(define-public (transfer-ip-ownership (ip-id uint) (new-owner principal) (transfer-type (string-ascii 32)))
  (let
    (
      (ip-data (unwrap! (map-get? ip-registry ip-id) err-not-found))
      (current-share (get share-percentage (get-ownership-share ip-id tx-sender)))
    )
    (asserts! (is-eq (get owner ip-data) tx-sender) err-unauthorized)
    (asserts! (get active ip-data) err-invalid-params)
    (asserts! (is-eq current-share u100) err-not-transferable)
    
    (map-set ip-registry ip-id (merge ip-data { owner: new-owner }))
    
    (map-delete ip-ownership-shares { ip-id: ip-id, owner: tx-sender })
    (map-set ip-ownership-shares 
      { ip-id: ip-id, owner: new-owner }
      { share-percentage: u100 }
    )
    
    (ok true)
  )
)

(define-public (add-fractional-owner (ip-id uint) (co-owner principal) (share uint))
  (let
    (
      (ip-data (unwrap! (map-get? ip-registry ip-id) err-not-found))
      (current-share (get share-percentage (get-ownership-share ip-id tx-sender)))
    )
    (asserts! (is-eq (get owner ip-data) tx-sender) err-unauthorized)
    (asserts! (<= share current-share) err-invalid-params)
    (asserts! (> share u0) err-invalid-params)
    
    (map-set ip-ownership-shares
      { ip-id: ip-id, owner: tx-sender }
      { share-percentage: (- current-share share) }
    )
    
    (map-set ip-ownership-shares
      { ip-id: ip-id, owner: co-owner }
      { share-percentage: share }
    )
    
    (ok true)
  )
)

(define-public (revoke-license (license-id uint))
  (let
    (
      (license (unwrap! (map-get? licenses license-id) err-not-found))
    )
    (asserts! (is-eq (get licensor license) tx-sender) err-unauthorized)
    (map-set licenses license-id (merge license { active: false }))
    (ok true)
  )
)

(define-public (verify-ip (ip-id uint))
  (let
    (
      (ip-data (unwrap! (map-get? ip-registry ip-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set ip-registry ip-id (merge ip-data { verified: true }))
    (ok true)
  )
)

(define-public (deactivate-ip (ip-id uint))
  (let
    (
      (ip-data (unwrap! (map-get? ip-registry ip-id) err-not-found))
    )
    (asserts! (is-eq (get owner ip-data) tx-sender) err-unauthorized)
    (map-set ip-registry ip-id (merge ip-data { active: false }))
    (ok true)
  )
)

;; title: ip-ledger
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

