;; Usage Monitor Contract
;; Tracks IP usage, calculates royalties, and manages payments

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-params (err u203))
(define-constant err-insufficient-funds (err u204))
(define-constant err-already-processed (err u205))
(define-constant err-payment-failed (err u206))

;; Data Variables
(define-data-var usage-nonce uint u0)
(define-data-var royalty-nonce uint u0)
(define-data-var infringement-nonce uint u0)

;; Usage Types
(define-constant usage-type-sales u1)
(define-constant usage-type-streams u2)
(define-constant usage-type-views u3)
(define-constant usage-type-manufacturing u4)
(define-constant usage-type-distribution u5)

;; Infringement Status
(define-constant status-reported u1)
(define-constant status-investigating u2)
(define-constant status-confirmed u3)
(define-constant status-settled u4)
(define-constant status-dismissed u5)

;; Data Maps
(define-map usage-records
  uint
  {
    ip-id: uint,
    license-id: uint,
    licensee: principal,
    usage-type: uint,
    quantity: uint,
    timestamp: uint,
    platform: (string-ascii 128),
    verified: bool,
    processed: bool
  }
)

(define-map royalty-calculations
  uint
  {
    usage-id: uint,
    ip-id: uint,
    rights-holder: principal,
    gross-amount: uint,
    royalty-rate: uint,
    royalty-amount: uint,
    minimum-guarantee: uint,
    calculated-at: uint,
    paid: bool
  }
)

(define-map royalty-payments
  { rights-holder: principal, period: uint }
  {
    total-earned: uint,
    total-paid: uint,
    payment-count: uint,
    last-payment: uint
  }
)

(define-map infringement-reports
  uint
  {
    ip-id: uint,
    reporter: principal,
    infringing-party: (optional principal),
    description: (string-utf8 512),
    evidence-url: (string-ascii 256),
    report-date: uint,
    status: uint,
    settlement-amount: uint,
    resolved: bool
  }
)

(define-map usage-analytics
  { ip-id: uint, period: uint }
  {
    total-usage: uint,
    total-revenue: uint,
    unique-licensees: uint,
    average-usage: uint
  }
)

(define-map platform-integrations
  (string-ascii 128)
  {
    active: bool,
    auto-report: bool,
    verification-required: bool
  }
)

;; Read-only functions
(define-read-only (get-usage-record (usage-id uint))
  (map-get? usage-records usage-id)
)

(define-read-only (get-royalty-calculation (royalty-id uint))
  (map-get? royalty-calculations royalty-id)
)

(define-read-only (get-infringement-report (report-id uint))
  (map-get? infringement-reports report-id)
)

(define-read-only (get-royalty-payments (rights-holder principal) (period uint))
  (default-to
    { total-earned: u0, total-paid: u0, payment-count: u0, last-payment: u0 }
    (map-get? royalty-payments { rights-holder: rights-holder, period: period })
  )
)

(define-read-only (get-usage-analytics (ip-id uint) (period uint))
  (map-get? usage-analytics { ip-id: ip-id, period: period })
)

(define-read-only (get-platform-status (platform (string-ascii 128)))
  (map-get? platform-integrations platform)
)

(define-read-only (calculate-royalty-amount (gross-amount uint) (royalty-rate uint))
  (/ (* gross-amount royalty-rate) u10000)
)

(define-read-only (get-current-usage-nonce)
  (var-get usage-nonce)
)

(define-read-only (get-current-infringement-nonce)
  (var-get infringement-nonce)
)

;; Public functions
(define-public (record-usage
  (ip-id uint)
  (license-id uint)
  (usage-type uint)
  (quantity uint)
  (platform (string-ascii 128))
)
  (let
    (
      (usage-id (+ (var-get usage-nonce) u1))
    )
    (asserts! (or
      (is-eq usage-type usage-type-sales)
      (is-eq usage-type usage-type-streams)
      (is-eq usage-type usage-type-views)
      (is-eq usage-type usage-type-manufacturing)
      (is-eq usage-type usage-type-distribution)
    ) err-invalid-params)
    (asserts! (> quantity u0) err-invalid-params)
    
    (map-set usage-records usage-id {
      ip-id: ip-id,
      license-id: license-id,
      licensee: tx-sender,
      usage-type: usage-type,
      quantity: quantity,
      timestamp: stacks-block-height,
      platform: platform,
      verified: false,
      processed: false
    })
    
    (var-set usage-nonce usage-id)
    (ok usage-id)
  )
)

(define-public (calculate-royalty
  (usage-id uint)
  (rights-holder principal)
  (gross-amount uint)
  (royalty-rate uint)
  (minimum-guarantee uint)
)
  (let
    (
      (royalty-id (+ (var-get royalty-nonce) u1))
      (usage (unwrap! (map-get? usage-records usage-id) err-not-found))
      (calculated-royalty (calculate-royalty-amount gross-amount royalty-rate))
      (final-royalty (if (> minimum-guarantee calculated-royalty)
                        minimum-guarantee
                        calculated-royalty))
    )
    (asserts! (not (get processed usage)) err-already-processed)
    (asserts! (<= royalty-rate u10000) err-invalid-params)
    
    (map-set royalty-calculations royalty-id {
      usage-id: usage-id,
      ip-id: (get ip-id usage),
      rights-holder: rights-holder,
      gross-amount: gross-amount,
      royalty-rate: royalty-rate,
      royalty-amount: final-royalty,
      minimum-guarantee: minimum-guarantee,
      calculated-at: stacks-block-height,
      paid: false
    })
    
    (map-set usage-records usage-id (merge usage { processed: true }))
    (var-set royalty-nonce royalty-id)
    (ok royalty-id)
  )
)

(define-public (distribute-royalty (royalty-id uint))
  (let
    (
      (royalty (unwrap! (map-get? royalty-calculations royalty-id) err-not-found))
      (rights-holder (get rights-holder royalty))
      (amount (get royalty-amount royalty))
      (current-period (/ stacks-block-height u2016))
    )
    (asserts! (not (get paid royalty)) err-already-processed)
    (asserts! (>= (stx-get-balance tx-sender) amount) err-insufficient-funds)
    
    (try! (stx-transfer? amount tx-sender rights-holder))
    
    (map-set royalty-calculations royalty-id (merge royalty { paid: true }))
    
    (let
      (
        (current-payments (get-royalty-payments rights-holder current-period))
      )
      (map-set royalty-payments
        { rights-holder: rights-holder, period: current-period }
        {
          total-earned: (+ (get total-earned current-payments) amount),
          total-paid: (+ (get total-paid current-payments) amount),
          payment-count: (+ (get payment-count current-payments) u1),
          last-payment: stacks-block-height
        }
      )
    )
    (ok true)
  )
)

(define-public (report-infringement
  (ip-id uint)
  (infringing-party (optional principal))
  (description (string-utf8 512))
  (evidence-url (string-ascii 256))
)
  (let
    (
      (report-id (+ (var-get infringement-nonce) u1))
    )
    (map-set infringement-reports report-id {
      ip-id: ip-id,
      reporter: tx-sender,
      infringing-party: infringing-party,
      description: description,
      evidence-url: evidence-url,
      report-date: stacks-block-height,
      status: status-reported,
      settlement-amount: u0,
      resolved: false
    })
    
    (var-set infringement-nonce report-id)
    (ok report-id)
  )
)

(define-public (update-infringement-status (report-id uint) (new-status uint))
  (let
    (
      (report (unwrap! (map-get? infringement-reports report-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (or
      (is-eq new-status status-investigating)
      (is-eq new-status status-confirmed)
      (is-eq new-status status-settled)
      (is-eq new-status status-dismissed)
    ) err-invalid-params)
    
    (map-set infringement-reports report-id (merge report { status: new-status }))
    (ok true)
  )
)

(define-public (settle-infringement (report-id uint) (settlement-amount uint))
  (let
    (
      (report (unwrap! (map-get? infringement-reports report-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (get resolved report)) err-already-processed)
    
    (map-set infringement-reports report-id 
      (merge report {
        settlement-amount: settlement-amount,
        status: status-settled,
        resolved: true
      })
    )
    (ok true)
  )
)

(define-public (verify-usage (usage-id uint))
  (let
    (
      (usage (unwrap! (map-get? usage-records usage-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set usage-records usage-id (merge usage { verified: true }))
    (ok true)
  )
)

(define-public (register-platform
  (platform (string-ascii 128))
  (auto-report bool)
  (verification-required bool)
)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set platform-integrations platform {
      active: true,
      auto-report: auto-report,
      verification-required: verification-required
    })
    (ok true)
  )
)

(define-public (update-analytics (ip-id uint) (period uint) (usage uint) (revenue uint))
  (let
    (
      (current-analytics (default-to
        { total-usage: u0, total-revenue: u0, unique-licensees: u0, average-usage: u0 }
        (map-get? usage-analytics { ip-id: ip-id, period: period })
      ))
    )
    (map-set usage-analytics
      { ip-id: ip-id, period: period }
      {
        total-usage: (+ (get total-usage current-analytics) usage),
        total-revenue: (+ (get total-revenue current-analytics) revenue),
        unique-licensees: (get unique-licensees current-analytics),
        average-usage: (/ (+ (get total-usage current-analytics) usage) u2)
      }
    )
    (ok true)
  )
)

;; title: usage-monitor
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

