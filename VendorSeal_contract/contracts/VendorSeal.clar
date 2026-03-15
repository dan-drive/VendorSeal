;; VendorSeal
;; Handles service-provider selection, performance scoring,
;; and competitive-bid governance with full audit trails.

;; =============================================================
;; CONSTANTS
;; =============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-OWNER             (err u100))
(define-constant ERR-NOT-AUTHORIZED        (err u101))
(define-constant ERR-VENDOR-EXISTS         (err u102))
(define-constant ERR-VENDOR-NOT-FOUND      (err u103))
(define-constant ERR-BID-NOT-FOUND         (err u104))
(define-constant ERR-PROJECT-NOT-FOUND     (err u105))
(define-constant ERR-PROJECT-EXISTS        (err u106))
(define-constant ERR-INVALID-SCORE         (err u107))
(define-constant ERR-INVALID-STATUS        (err u108))
(define-constant ERR-BID-WINDOW-CLOSED     (err u109))
(define-constant ERR-BID-WINDOW-OPEN       (err u110))
(define-constant ERR-ALREADY-BID           (err u111))
(define-constant ERR-ALREADY-SCORED        (err u112))
(define-constant ERR-VENDOR-INACTIVE       (err u113))
(define-constant ERR-INVALID-AMOUNT        (err u114))
(define-constant ERR-SELF-SCORE            (err u115))
(define-constant ERR-NOT-SELECTED-VENDOR   (err u116))
(define-constant ERR-PROJECT-NOT-COMPLETE  (err u117))
(define-constant ERR-INVALID-PARAM         (err u118))

;; Vendor status values
(define-constant VENDOR-STATUS-ACTIVE    u1)
(define-constant VENDOR-STATUS-INACTIVE  u2)
(define-constant VENDOR-STATUS-SUSPENDED u3)

;; Project status values
(define-constant PROJECT-STATUS-DRAFT      u1)
(define-constant PROJECT-STATUS-OPEN       u2)  ;; accepting bids
(define-constant PROJECT-STATUS-EVALUATING u3)  ;; bid window closed, evaluating
(define-constant PROJECT-STATUS-AWARDED    u4)  ;; vendor selected
(define-constant PROJECT-STATUS-ACTIVE     u5)  ;; work in progress
(define-constant PROJECT-STATUS-COMPLETE   u6)  ;; work finished, scoring allowed
(define-constant PROJECT-STATUS-CANCELLED  u7)

;; Score range 1-100
(define-constant SCORE-MIN u1)
(define-constant SCORE-MAX u100)

;; =============================================================
;; DATA VARS
;; =============================================================

(define-data-var next-vendor-id  uint u1)
(define-data-var next-project-id uint u1)
(define-data-var next-bid-id     uint u1)
(define-data-var next-audit-id   uint u1)
(define-data-var next-score-id   uint u1)

;; =============================================================
;; DATA MAPS
;; =============================================================

;; ----- Vendors -----------------------------------------------
(define-map vendors
  { vendor-id: uint }
  {
    owner:          principal,
    name:           (string-ascii 80),
    category:       (string-ascii 40),
    status:         uint,
    total-score:    uint,   ;; cumulative score points
    score-count:    uint,   ;; number of score submissions
    projects-won:   uint,
    registered-at:  uint,   ;; stacks-block-height at registration
    updated-at:     uint
  }
)

;; Reverse lookup: principal -> vendor-id
(define-map principal-to-vendor
  { owner: principal }
  { vendor-id: uint }
)

;; ----- Projects ----------------------------------------------
(define-map projects
  { project-id: uint }
  {
    creator:          principal,
    title:            (string-ascii 120),
    description:      (string-ascii 300),
    budget-ustx:      uint,
    status:           uint,
    bid-open-height:  uint,   ;; block at which bidding opened
    bid-close-height: uint,   ;; block at which bidding closes
    selected-vendor:  (optional uint),
    awarded-bid-id:   (optional uint),
    created-at:       uint,
    updated-at:       uint
  }
)

;; Tracks who created which project for auth checks
(define-map project-creators
  { project-id: uint }
  { creator: principal }
)

;; ----- Bids --------------------------------------------------
(define-map bids
  { bid-id: uint }
  {
    project-id:      uint,
    vendor-id:       uint,
    amount-ustx:     uint,
    proposal:        (string-ascii 300),
    delivery-blocks: uint,   ;; estimated delivery in blocks
    status:          uint,   ;; 1=pending, 2=accepted, 3=rejected
    submitted-at:    uint
  }
)

;; Prevent duplicate bids: (project-id, vendor-id) -> bid-id
(define-map project-vendor-bid
  { project-id: uint, vendor-id: uint }
  { bid-id: uint }
)

;; ----- Performance scores ------------------------------------
(define-map performance-scores
  { score-id: uint }
  {
    project-id:   uint,
    vendor-id:    uint,
    scorer:       principal,
    score:        uint,   ;; 1-100
    comment:      (string-ascii 200),
    submitted-at: uint
  }
)

;; Prevent duplicate scoring per project per scorer
(define-map project-scorer
  { project-id: uint, scorer: principal }
  { score-id: uint }
)

;; ----- Audit trail -------------------------------------------
(define-map audit-log
  { audit-id: uint }
  {
    actor:        principal,
    action:       (string-ascii 60),
    entity-type:  (string-ascii 20),  ;; "vendor" | "project" | "bid" | "score"
    entity-id:    uint,
    detail:       (string-ascii 120),
    block-height: uint
  }
)

;; =============================================================
;; PRIVATE HELPERS
;; =============================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (record-audit
    (action      (string-ascii 60))
    (entity-type (string-ascii 20))
    (entity-id   uint)
    (detail      (string-ascii 120))
  )
  (let ((aid (var-get next-audit-id)))
    (map-set audit-log
      { audit-id: aid }
      {
        actor:        tx-sender,
        action:       action,
        entity-type:  entity-type,
        entity-id:    entity-id,
        detail:       detail,
        block-height: stacks-block-height
      }
    )
    (var-set next-audit-id (+ aid u1))
    aid
  )
)

(define-private (get-vendor-id-for-sender)
  (map-get? principal-to-vendor { owner: tx-sender })
)

(define-private (vendor-is-active (vendor-id uint))
  (match (map-get? vendors { vendor-id: vendor-id })
    v (is-eq (get status v) VENDOR-STATUS-ACTIVE)
    false
  )
)

(define-private (project-exists (project-id uint))
  (is-some (map-get? projects { project-id: project-id }))
)

(define-private (bid-window-open (project-id uint))
  (match (map-get? projects { project-id: project-id })
    p (and
        (is-eq (get status p) PROJECT-STATUS-OPEN)
        (<= stacks-block-height (get bid-close-height p))
      )
    false
  )
)

;; =============================================================
;; VENDOR REGISTRATION & MANAGEMENT
;; =============================================================

;; Register a new vendor account.
(define-public (register-vendor
    (name     (string-ascii 80))
    (category (string-ascii 40))
  )
  (let ((vid (var-get next-vendor-id)))
    (asserts! (> (len name) u0) ERR-INVALID-PARAM)
    (asserts! (> (len category) u0) ERR-INVALID-PARAM)
    (asserts! (is-none (map-get? principal-to-vendor { owner: tx-sender })) ERR-VENDOR-EXISTS)
    (map-set vendors
      { vendor-id: vid }
      {
        owner:         tx-sender,
        name:          name,
        category:      category,
        status:        VENDOR-STATUS-ACTIVE,
        total-score:   u0,
        score-count:   u0,
        projects-won:  u0,
        registered-at: stacks-block-height,
        updated-at:    stacks-block-height
      }
    )
    (map-set principal-to-vendor { owner: tx-sender } { vendor-id: vid })
    (var-set next-vendor-id (+ vid u1))
    (record-audit "register-vendor" "vendor" vid name)
    (ok vid)
  )
)

;; Update own vendor profile (name / category).
(define-public (update-vendor-profile
    (name     (string-ascii 80))
    (category (string-ascii 40))
  )
  (let (
    (lookup (unwrap! (get-vendor-id-for-sender) ERR-VENDOR-NOT-FOUND))
    (vid    (get vendor-id lookup))
    (v      (unwrap! (map-get? vendors { vendor-id: vid }) ERR-VENDOR-NOT-FOUND))
  )
    (asserts! (> (len name) u0) ERR-INVALID-PARAM)
    (map-set vendors
      { vendor-id: vid }
      (merge v {
        name:       name,
        category:   category,
        updated-at: stacks-block-height
      })
    )
    (record-audit "update-vendor-profile" "vendor" vid name)
    (ok vid)
  )
)

;; Contract owner changes a vendor's status.
(define-public (set-vendor-status (vendor-id uint) (new-status uint))
  (let ((v (unwrap! (map-get? vendors { vendor-id: vendor-id }) ERR-VENDOR-NOT-FOUND)))
    (asserts! (is-owner) ERR-NOT-OWNER)
    (asserts!
      (or
        (is-eq new-status VENDOR-STATUS-ACTIVE)
        (is-eq new-status VENDOR-STATUS-INACTIVE)
        (is-eq new-status VENDOR-STATUS-SUSPENDED)
      )
      ERR-INVALID-STATUS
    )
    (map-set vendors
      { vendor-id: vendor-id }
      (merge v { status: new-status, updated-at: stacks-block-height })
    )
    (record-audit "set-vendor-status" "vendor" vendor-id "status-changed")
    (ok true)
  )
)

;; =============================================================
;; PROJECT MANAGEMENT
;; =============================================================

;; Create a new project in DRAFT status.
(define-public (create-project
    (title        (string-ascii 120))
    (description  (string-ascii 300))
    (budget-ustx  uint)
  )
  (let ((pid (var-get next-project-id)))
    (asserts! (> (len title) u0) ERR-INVALID-PARAM)
    (asserts! (> budget-ustx u0) ERR-INVALID-AMOUNT)
    (map-set projects
      { project-id: pid }
      {
        creator:          tx-sender,
        title:            title,
        description:      description,
        budget-ustx:      budget-ustx,
        status:           PROJECT-STATUS-DRAFT,
        bid-open-height:  u0,
        bid-close-height: u0,
        selected-vendor:  none,
        awarded-bid-id:   none,
        created-at:       stacks-block-height,
        updated-at:       stacks-block-height
      }
    )
    (map-set project-creators { project-id: pid } { creator: tx-sender })
    (var-set next-project-id (+ pid u1))
    (record-audit "create-project" "project" pid title)
    (ok pid)
  )
)

;; Open bidding on a project for a given number of blocks.
(define-public (open-bidding (project-id uint) (open-for-blocks uint))
  (let (
    (p           (unwrap! (map-get? projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
    (creator-rec (unwrap! (map-get? project-creators { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get creator creator-rec)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status p) PROJECT-STATUS-DRAFT) ERR-INVALID-STATUS)
    (asserts! (> open-for-blocks u0) ERR-INVALID-PARAM)
    (map-set projects
      { project-id: project-id }
      (merge p {
        status:           PROJECT-STATUS-OPEN,
        bid-open-height:  stacks-block-height,
        bid-close-height: (+ stacks-block-height open-for-blocks),
        updated-at:       stacks-block-height
      })
    )
    (record-audit "open-bidding" "project" project-id "bid-window-opened")
    (ok true)
  )
)

;; Close the bid window (moves to EVALUATING). Callable by anyone once window expires.
(define-public (close-bidding (project-id uint))
  (let ((p (unwrap! (map-get? projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND)))
    (asserts! (is-eq (get status p) PROJECT-STATUS-OPEN) ERR-INVALID-STATUS)
    (asserts! (> stacks-block-height (get bid-close-height p)) ERR-BID-WINDOW-OPEN)
    (map-set projects
      { project-id: project-id }
      (merge p { status: PROJECT-STATUS-EVALUATING, updated-at: stacks-block-height })
    )
    (record-audit "close-bidding" "project" project-id "evaluating")
    (ok true)
  )
)

;; Project creator awards the contract to a specific bid.
(define-public (award-project (project-id uint) (bid-id uint))
  (let (
    (p           (unwrap! (map-get? projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
    (b           (unwrap! (map-get? bids { bid-id: bid-id }) ERR-BID-NOT-FOUND))
    (creator-rec (unwrap! (map-get? project-creators { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
    (vid         (get vendor-id b))
    (v           (unwrap! (map-get? vendors { vendor-id: vid }) ERR-VENDOR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get creator creator-rec)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status p) PROJECT-STATUS-EVALUATING) ERR-INVALID-STATUS)
    (asserts! (is-eq (get project-id b) project-id) ERR-INVALID-PARAM)
    (asserts! (vendor-is-active vid) ERR-VENDOR-INACTIVE)
    ;; Mark winning bid as accepted
    (map-set bids { bid-id: bid-id } (merge b { status: u2 }))
    ;; Update project record
    (map-set projects
      { project-id: project-id }
      (merge p {
        status:          PROJECT-STATUS-AWARDED,
        selected-vendor: (some vid),
        awarded-bid-id:  (some bid-id),
        updated-at:      stacks-block-height
      })
    )
    ;; Increment vendor win counter
    (map-set vendors
      { vendor-id: vid }
      (merge v { projects-won: (+ (get projects-won v) u1), updated-at: stacks-block-height })
    )
    (record-audit "award-project" "project" project-id "vendor-awarded")
    (ok true)
  )
)

;; Project creator or selected vendor confirms work has started.
(define-public (start-project (project-id uint))
  (let (
    (p            (unwrap! (map-get? projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
    (creator-rec  (unwrap! (map-get? project-creators { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
    (vendor-lookup (get-vendor-id-for-sender))
    (selected-vid (get selected-vendor p))
  )
    (asserts! (is-eq (get status p) PROJECT-STATUS-AWARDED) ERR-INVALID-STATUS)
    (asserts!
      (or
        (is-eq tx-sender (get creator creator-rec))
        (match vendor-lookup
          vl (is-eq (some (get vendor-id vl)) selected-vid)
          false
        )
      )
      ERR-NOT-AUTHORIZED
    )
    (map-set projects
      { project-id: project-id }
      (merge p { status: PROJECT-STATUS-ACTIVE, updated-at: stacks-block-height })
    )
    (record-audit "start-project" "project" project-id "work-started")
    (ok true)
  )
)

;; Project creator marks project complete, enabling scoring.
(define-public (complete-project (project-id uint))
  (let (
    (p           (unwrap! (map-get? projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
    (creator-rec (unwrap! (map-get? project-creators { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get creator creator-rec)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status p) PROJECT-STATUS-ACTIVE) ERR-INVALID-STATUS)
    (map-set projects
      { project-id: project-id }
      (merge p { status: PROJECT-STATUS-COMPLETE, updated-at: stacks-block-height })
    )
    (record-audit "complete-project" "project" project-id "work-complete")
    (ok true)
  )
)

;; Project creator cancels a DRAFT or OPEN project.
(define-public (cancel-project (project-id uint))
  (let (
    (p           (unwrap! (map-get? projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
    (creator-rec (unwrap! (map-get? project-creators { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get creator creator-rec)) ERR-NOT-AUTHORIZED)
    (asserts!
      (or
        (is-eq (get status p) PROJECT-STATUS-DRAFT)
        (is-eq (get status p) PROJECT-STATUS-OPEN)
      )
      ERR-INVALID-STATUS
    )
    (map-set projects
      { project-id: project-id }
      (merge p { status: PROJECT-STATUS-CANCELLED, updated-at: stacks-block-height })
    )
    (record-audit "cancel-project" "project" project-id "cancelled")
    (ok true)
  )
)

;; =============================================================
;; BID SUBMISSION
;; =============================================================

;; Registered, active vendor submits a competitive bid.
(define-public (submit-bid
    (project-id      uint)
    (amount-ustx     uint)
    (proposal        (string-ascii 300))
    (delivery-blocks uint)
  )
  (let (
    (lookup (unwrap! (get-vendor-id-for-sender) ERR-VENDOR-NOT-FOUND))
    (vid    (get vendor-id lookup))
    (bid-id (var-get next-bid-id))
  )
    (asserts! (vendor-is-active vid) ERR-VENDOR-INACTIVE)
    (asserts! (project-exists project-id) ERR-PROJECT-NOT-FOUND)
    (asserts! (bid-window-open project-id) ERR-BID-WINDOW-CLOSED)
    (asserts! (> amount-ustx u0) ERR-INVALID-AMOUNT)
    (asserts! (> (len proposal) u0) ERR-INVALID-PARAM)
    (asserts! (> delivery-blocks u0) ERR-INVALID-PARAM)
    (asserts! (is-none (map-get? project-vendor-bid { project-id: project-id, vendor-id: vid })) ERR-ALREADY-BID)
    (map-set bids
      { bid-id: bid-id }
      {
        project-id:      project-id,
        vendor-id:       vid,
        amount-ustx:     amount-ustx,
        proposal:        proposal,
        delivery-blocks: delivery-blocks,
        status:          u1,
        submitted-at:    stacks-block-height
      }
    )
    (map-set project-vendor-bid { project-id: project-id, vendor-id: vid } { bid-id: bid-id })
    (var-set next-bid-id (+ bid-id u1))
    (record-audit "submit-bid" "bid" bid-id "bid-submitted")
    (ok bid-id)
  )
)

;; Vendor revises their bid while the window is still open.
(define-public (update-bid
    (bid-id          uint)
    (amount-ustx     uint)
    (proposal        (string-ascii 300))
    (delivery-blocks uint)
  )
  (let (
    (b      (unwrap! (map-get? bids { bid-id: bid-id }) ERR-BID-NOT-FOUND))
    (lookup (unwrap! (get-vendor-id-for-sender) ERR-VENDOR-NOT-FOUND))
    (vid    (get vendor-id lookup))
  )
    (asserts! (is-eq vid (get vendor-id b)) ERR-NOT-AUTHORIZED)
    (asserts! (bid-window-open (get project-id b)) ERR-BID-WINDOW-CLOSED)
    (asserts! (> amount-ustx u0) ERR-INVALID-AMOUNT)
    (asserts! (> (len proposal) u0) ERR-INVALID-PARAM)
    (map-set bids
      { bid-id: bid-id }
      (merge b {
        amount-ustx:     amount-ustx,
        proposal:        proposal,
        delivery-blocks: delivery-blocks
      })
    )
    (record-audit "update-bid" "bid" bid-id "bid-updated")
    (ok true)
  )
)

;; =============================================================
;; PERFORMANCE SCORING
;; =============================================================

;; Score the selected vendor once a project is COMPLETE.
;; Any principal except the vendor owner may submit one score per project.
(define-public (score-vendor
    (project-id uint)
    (score      uint)
    (comment    (string-ascii 200))
  )
  (let (
    (p   (unwrap! (map-get? projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND))
    (vid (unwrap! (get selected-vendor p) ERR-NOT-SELECTED-VENDOR))
    (v   (unwrap! (map-get? vendors { vendor-id: vid }) ERR-VENDOR-NOT-FOUND))
    (sid (var-get next-score-id))
  )
    (asserts! (is-eq (get status p) PROJECT-STATUS-COMPLETE) ERR-PROJECT-NOT-COMPLETE)
    (asserts! (and (>= score SCORE-MIN) (<= score SCORE-MAX)) ERR-INVALID-SCORE)
    (asserts! (is-none (map-get? project-scorer { project-id: project-id, scorer: tx-sender })) ERR-ALREADY-SCORED)
    (asserts! (not (is-eq tx-sender (get owner v))) ERR-SELF-SCORE)
    (map-set performance-scores
      { score-id: sid }
      {
        project-id:   project-id,
        vendor-id:    vid,
        scorer:       tx-sender,
        score:        score,
        comment:      comment,
        submitted-at: stacks-block-height
      }
    )
    (map-set project-scorer { project-id: project-id, scorer: tx-sender } { score-id: sid })
    ;; Update vendor aggregate score
    (map-set vendors
      { vendor-id: vid }
      (merge v {
        total-score: (+ (get total-score v) score),
        score-count: (+ (get score-count v) u1),
        updated-at:  stacks-block-height
      })
    )
    (var-set next-score-id (+ sid u1))
    (record-audit "score-vendor" "score" sid "performance-scored")
    (ok sid)
  )
)

;; =============================================================
;; ADMIN / GOVERNANCE FUNCTIONS
;; =============================================================

;; Contract owner can override any project's status (governance escape hatch).
(define-public (admin-set-project-status (project-id uint) (new-status uint))
  (let ((p (unwrap! (map-get? projects { project-id: project-id }) ERR-PROJECT-NOT-FOUND)))
    (asserts! (is-owner) ERR-NOT-OWNER)
    (asserts! (and (>= new-status u1) (<= new-status u7)) ERR-INVALID-STATUS)
    (map-set projects
      { project-id: project-id }
      (merge p { status: new-status, updated-at: stacks-block-height })
    )
    (record-audit "admin-set-project-status" "project" project-id "admin-override")
    (ok true)
  )
)

;; =============================================================
;; READ-ONLY FUNCTIONS
;; =============================================================

(define-read-only (get-vendor (vendor-id uint))
  (map-get? vendors { vendor-id: vendor-id })
)

(define-read-only (get-vendor-by-principal (addr principal))
  (match (map-get? principal-to-vendor { owner: addr })
    lookup (map-get? vendors { vendor-id: (get vendor-id lookup) })
    none
  )
)

;; Returns the integer average score for a vendor (0 if unscored).
(define-read-only (get-vendor-average-score (vendor-id uint))
  (match (map-get? vendors { vendor-id: vendor-id })
    v (if (> (get score-count v) u0)
        (some (/ (get total-score v) (get score-count v)))
        (some u0)
      )
    none
  )
)

(define-read-only (get-project (project-id uint))
  (map-get? projects { project-id: project-id })
)

(define-read-only (get-bid (bid-id uint))
  (map-get? bids { bid-id: bid-id })
)

(define-read-only (get-bid-for-vendor-on-project (project-id uint) (vendor-id uint))
  (match (map-get? project-vendor-bid { project-id: project-id, vendor-id: vendor-id })
    rec (map-get? bids { bid-id: (get bid-id rec) })
    none
  )
)

(define-read-only (get-performance-score (score-id uint))
  (map-get? performance-scores { score-id: score-id })
)

(define-read-only (get-score-for-project-scorer (project-id uint) (scorer principal))
  (match (map-get? project-scorer { project-id: project-id, scorer: scorer })
    rec (map-get? performance-scores { score-id: (get score-id rec) })
    none
  )
)

(define-read-only (get-audit-entry (audit-id uint))
  (map-get? audit-log { audit-id: audit-id })
)

(define-read-only (get-next-vendor-id)
  (var-get next-vendor-id)
)

(define-read-only (get-next-project-id)
  (var-get next-project-id)
)

(define-read-only (get-next-bid-id)
  (var-get next-bid-id)
)

(define-read-only (get-next-score-id)
  (var-get next-score-id)
)

(define-read-only (get-next-audit-id)
  (var-get next-audit-id)
)

(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)

(define-read-only (is-bid-window-open (project-id uint))
  (bid-window-open project-id)
)

(define-read-only (get-project-status-label (status uint))
  (if (is-eq status PROJECT-STATUS-DRAFT)      "draft"
  (if (is-eq status PROJECT-STATUS-OPEN)       "open"
  (if (is-eq status PROJECT-STATUS-EVALUATING) "evaluating"
  (if (is-eq status PROJECT-STATUS-AWARDED)    "awarded"
  (if (is-eq status PROJECT-STATUS-ACTIVE)     "active"
  (if (is-eq status PROJECT-STATUS-COMPLETE)   "complete"
  (if (is-eq status PROJECT-STATUS-CANCELLED)  "cancelled"
  "unknown")))))))
)

(define-read-only (get-vendor-status-label (status uint))
  (if (is-eq status VENDOR-STATUS-ACTIVE)    "active"
  (if (is-eq status VENDOR-STATUS-INACTIVE)  "inactive"
  (if (is-eq status VENDOR-STATUS-SUSPENDED) "suspended"
  "unknown")))
)
