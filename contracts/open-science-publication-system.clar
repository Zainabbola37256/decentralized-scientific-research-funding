;; title: open-science-publication-system
;; version: 1.0.0
;; summary: Open-access scientific publication platform with decentralized peer review
;; description: Enables paywall-free research publication, community peer review,
;;              reputation token rewards, and open data sharing for reproducible science

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-invalid-input (err u204))
(define-constant err-already-reviewed (err u205))
(define-constant err-not-qualified (err u206))
(define-constant err-publication-closed (err u207))
(define-constant err-invalid-score (err u208))
(define-constant err-insufficient-reputation (err u209))

;; Publication status constants
(define-constant status-submitted u1)
(define-constant status-under-review u2)
(define-constant status-published u3)
(define-constant status-rejected u4)

;; Review decision constants
(define-constant decision-approve u1)
(define-constant decision-reject u2)
(define-constant decision-revise u3)

;; Reputation thresholds
(define-constant min-reviewer-reputation u100)
(define-constant review-reward u50)
(define-constant publication-reward u200)
(define-constant replication-reward u150)

;; Data Variables
(define-data-var publication-nonce uint u0)
(define-data-var review-nonce uint u0)

;; Data Maps
(define-map publications
  uint
  {
    author: principal,
    title: (string-ascii 200),
    abstract: (string-ascii 1000),
    methodology: (string-ascii 500),
    data-hash: (buff 32),
    status: uint,
    submitted-at: uint,
    published-at: uint,
    total-reviews: uint,
    average-score: uint,
    citations: uint,
    replications: uint
  }
)

(define-map publication-reviews
  { publication-id: uint, reviewer: principal }
  {
    score: uint,
    decision: uint,
    comments: (string-ascii 500),
    reviewed-at: uint,
    helpful-votes: uint
  }
)

(define-map scientists
  principal
  {
    name: (string-ascii 100),
    reputation: uint,
    publications: uint,
    reviews-completed: uint,
    verified: bool,
    registered-at: uint
  }
)

(define-map publication-data
  uint
  {
    dataset-url: (string-ascii 200),
    code-repository: (string-ascii 200),
    license: (string-ascii 50),
    accessible: bool
  }
)

(define-map replication-studies
  { original-id: uint, replication-id: uint }
  {
    replicator: principal,
    outcome: (string-ascii 100),
    confirmed: bool,
    submitted-at: uint
  }
)

(define-map author-publications
  { author: principal, publication-id: uint }
  bool
)

(define-map reviewer-history
  { reviewer: principal, publication-id: uint }
  bool
)

;; Public Functions

;; Register as a scientist
(define-public (register-scientist (name (string-ascii 100)))
  (let
    (
      (existing (map-get? scientists tx-sender))
    )
    (asserts! (is-none existing) err-already-exists)
    
    (map-set scientists tx-sender {
      name: name,
      reputation: u100,
      publications: u0,
      reviews-completed: u0,
      verified: false,
      registered-at: stacks-block-height
    })
    (ok true)
  )
)

;; Submit a research publication
(define-public (submit-publication
    (title (string-ascii 200))
    (abstract (string-ascii 1000))
    (methodology (string-ascii 500))
    (data-hash (buff 32))
    (dataset-url (string-ascii 200))
    (code-repository (string-ascii 200))
    (license (string-ascii 50)))
  (let
    (
      (publication-id (+ (var-get publication-nonce) u1))
      (scientist (unwrap! (map-get? scientists tx-sender) err-not-qualified))
    )
    (asserts! (> (get reputation scientist) u0) err-not-qualified)
    
    (map-set publications publication-id {
      author: tx-sender,
      title: title,
      abstract: abstract,
      methodology: methodology,
      data-hash: data-hash,
      status: status-submitted,
      submitted-at: stacks-block-height,
      published-at: u0,
      total-reviews: u0,
      average-score: u0,
      citations: u0,
      replications: u0
    })
    
    (map-set publication-data publication-id {
      dataset-url: dataset-url,
      code-repository: code-repository,
      license: license,
      accessible: true
    })
    
    (map-set author-publications 
      { author: tx-sender, publication-id: publication-id }
      true
    )
    
    (var-set publication-nonce publication-id)
    (ok publication-id)
  )
)

;; Submit peer review
(define-public (submit-review
    (publication-id uint)
    (score uint)
    (decision uint)
    (comments (string-ascii 500)))
  (let
    (
      (publication (unwrap! (map-get? publications publication-id) err-not-found))
      (reviewer (unwrap! (map-get? scientists tx-sender) err-not-qualified))
      (existing-review (map-get? publication-reviews { publication-id: publication-id, reviewer: tx-sender }))
    )
    (asserts! (is-none existing-review) err-already-reviewed)
    (asserts! (>= (get reputation reviewer) min-reviewer-reputation) err-insufficient-reputation)
    (asserts! (not (is-eq (get author publication) tx-sender)) err-unauthorized)
    (asserts! (and (>= score u0) (<= score u100)) err-invalid-score)
    (asserts! (<= decision decision-revise) err-invalid-input)
    
    (map-set publication-reviews
      { publication-id: publication-id, reviewer: tx-sender }
      {
        score: score,
        decision: decision,
        comments: comments,
        reviewed-at: stacks-block-height,
        helpful-votes: u0
      }
    )
    
    (map-set reviewer-history
      { reviewer: tx-sender, publication-id: publication-id }
      true
    )
    
    ;; Update publication review count and average score
    (let
      (
        (new-total-reviews (+ (get total-reviews publication) u1))
        (current-total-score (* (get average-score publication) (get total-reviews publication)))
        (new-average (/ (+ current-total-score score) new-total-reviews))
      )
      (map-set publications publication-id
        (merge publication {
          total-reviews: new-total-reviews,
          average-score: new-average,
          status: status-under-review
        })
      )
    )
    
    ;; Reward reviewer with reputation tokens
    (map-set scientists tx-sender
      (merge reviewer {
        reputation: (+ (get reputation reviewer) review-reward),
        reviews-completed: (+ (get reviews-completed reviewer) u1)
      })
    )
    
    (ok true)
  )
)

;; Publish approved research
(define-public (publish-research (publication-id uint))
  (let
    (
      (publication (unwrap! (map-get? publications publication-id) err-not-found))
      (author-data (unwrap! (map-get? scientists (get author publication)) err-not-found))
    )
    (asserts! (is-eq (get author publication) tx-sender) err-unauthorized)
    (asserts! (>= (get total-reviews publication) u3) err-invalid-input)
    (asserts! (>= (get average-score publication) u70) err-invalid-input)
    (asserts! (is-eq (get status publication) status-under-review) err-publication-closed)
    
    (map-set publications publication-id
      (merge publication {
        status: status-published,
        published-at: stacks-block-height
      })
    )
    
    ;; Reward author with reputation tokens
    (map-set scientists (get author publication)
      (merge author-data {
        reputation: (+ (get reputation author-data) publication-reward),
        publications: (+ (get publications author-data) u1)
      })
    )
    
    (ok true)
  )
)

;; Submit replication study
(define-public (submit-replication
    (original-id uint)
    (replication-id uint)
    (outcome (string-ascii 100))
    (confirmed bool))
  (let
    (
      (original (unwrap! (map-get? publications original-id) err-not-found))
      (replicator (unwrap! (map-get? scientists tx-sender) err-not-qualified))
    )
    (asserts! (is-eq (get status original) status-published) err-publication-closed)
    (asserts! (not (is-eq (get author original) tx-sender)) err-unauthorized)
    
    (map-set replication-studies
      { original-id: original-id, replication-id: replication-id }
      {
        replicator: tx-sender,
        outcome: outcome,
        confirmed: confirmed,
        submitted-at: stacks-block-height
      }
    )
    
    ;; Update original publication replication count
    (map-set publications original-id
      (merge original {
        replications: (+ (get replications original) u1)
      })
    )
    
    ;; Reward replicator
    (map-set scientists tx-sender
      (merge replicator {
        reputation: (+ (get reputation replicator) replication-reward)
      })
    )
    
    (ok true)
  )
)

;; Add citation to publication
(define-public (add-citation (publication-id uint))
  (let
    (
      (publication (unwrap! (map-get? publications publication-id) err-not-found))
    )
    (asserts! (is-eq (get status publication) status-published) err-publication-closed)
    
    (map-set publications publication-id
      (merge publication {
        citations: (+ (get citations publication) u1)
      })
    )
    (ok true)
  )
)

;; Vote review as helpful
(define-public (vote-helpful-review (publication-id uint) (reviewer principal))
  (let
    (
      (review (unwrap! (map-get? publication-reviews { publication-id: publication-id, reviewer: reviewer }) err-not-found))
    )
    (map-set publication-reviews
      { publication-id: publication-id, reviewer: reviewer }
      (merge review {
        helpful-votes: (+ (get helpful-votes review) u1)
      })
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-publication (publication-id uint))
  (ok (map-get? publications publication-id))
)

(define-read-only (get-publication-data (publication-id uint))
  (ok (map-get? publication-data publication-id))
)

(define-read-only (get-review (publication-id uint) (reviewer principal))
  (ok (map-get? publication-reviews { publication-id: publication-id, reviewer: reviewer }))
)

(define-read-only (get-scientist (scientist principal))
  (ok (map-get? scientists scientist))
)

(define-read-only (get-replication (original-id uint) (replication-id uint))
  (ok (map-get? replication-studies { original-id: original-id, replication-id: replication-id }))
)

(define-read-only (has-reviewed (reviewer principal) (publication-id uint))
  (ok (default-to false (map-get? reviewer-history { reviewer: reviewer, publication-id: publication-id })))
)

(define-read-only (is-author (author principal) (publication-id uint))
  (ok (default-to false (map-get? author-publications { author: author, publication-id: publication-id })))
)

(define-read-only (get-current-publication-id)
  (ok (var-get publication-nonce))
)

;; Private Functions

(define-private (calculate-reputation-change (score uint))
  (if (>= score u80)
    u100
    (if (>= score u60)
      u50
      u0
    )
  )
)

