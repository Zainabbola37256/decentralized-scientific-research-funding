;; title: research-project-crowdfunding
;; version: 1.0.0
;; summary: Enables crowdfunding for scientific research with milestone-based fund release
;; description: Manages research project proposals, crowdfunding, token issuance for IP rights,
;;              milestone tracking, and fund distribution with full transparency

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-project-closed (err u105))
(define-constant err-goal-not-met (err u106))
(define-constant err-milestone-incomplete (err u107))
(define-constant err-already-funded (err u108))
(define-constant err-invalid-milestone (err u109))
(define-constant err-insufficient-balance (err u110))

;; Project status constants
(define-constant status-active u1)
(define-constant status-funded u2)
(define-constant status-completed u3)
(define-constant status-cancelled u4)

;; Data Variables
(define-data-var project-nonce uint u0)
(define-data-var milestone-nonce uint u0)

;; Data Maps
(define-map projects
  uint
  {
    researcher: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    funding-goal: uint,
    total-funded: uint,
    status: uint,
    created-at: uint,
    deadline: uint,
    total-milestones: uint,
    completed-milestones: uint
  }
)

(define-map project-milestones
  { project-id: uint, milestone-id: uint }
  {
    description: (string-ascii 200),
    funding-amount: uint,
    completed: bool,
    verified: bool,
    completed-at: uint
  }
)

(define-map project-backers
  { project-id: uint, backer: principal }
  {
    amount: uint,
    tokens-issued: uint,
    backed-at: uint
  }
)

(define-map backer-projects
  { backer: principal, project-id: uint }
  bool
)

(define-map project-budgets
  { project-id: uint }
  {
    total-allocated: uint,
    total-spent: uint,
    available: uint
  }
)

(define-map research-tokens
  { project-id: uint, holder: principal }
  uint
)

;; Public Functions

;; Create a new research project proposal
(define-public (create-project 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (funding-goal uint)
    (deadline uint)
    (total-milestones uint))
  (let
    (
      (project-id (+ (var-get project-nonce) u1))
    )
    (asserts! (> funding-goal u0) err-invalid-amount)
    (asserts! (> deadline stacks-block-height) err-invalid-amount)
    (asserts! (> total-milestones u0) err-invalid-milestone)
    
    (map-set projects project-id {
      researcher: tx-sender,
      title: title,
      description: description,
      funding-goal: funding-goal,
      total-funded: u0,
      status: status-active,
      created-at: stacks-block-height,
      deadline: deadline,
      total-milestones: total-milestones,
      completed-milestones: u0
    })
    
    (map-set project-budgets { project-id: project-id } {
      total-allocated: u0,
      total-spent: u0,
      available: u0
    })
    
    (var-set project-nonce project-id)
    (ok project-id)
  )
)

;; Add milestone to a project
(define-public (add-milestone
    (project-id uint)
    (milestone-id uint)
    (description (string-ascii 200))
    (funding-amount uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) err-not-found))
    )
    (asserts! (is-eq (get researcher project) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status project) status-active) err-project-closed)
    (asserts! (> funding-amount u0) err-invalid-amount)
    (asserts! (<= milestone-id (get total-milestones project)) err-invalid-milestone)
    
    (map-set project-milestones 
      { project-id: project-id, milestone-id: milestone-id }
      {
        description: description,
        funding-amount: funding-amount,
        completed: false,
        verified: false,
        completed-at: u0
      }
    )
    (ok true)
  )
)

;; Back a research project
(define-public (fund-project (project-id uint) (amount uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) err-not-found))
      (existing-backing (default-to 
        { amount: u0, tokens-issued: u0, backed-at: u0 }
        (map-get? project-backers { project-id: project-id, backer: tx-sender })
      ))
      (new-total (+ (get total-funded project) amount))
      (tokens-to-issue (calculate-token-share amount (get funding-goal project)))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (is-eq (get status project) status-active) err-project-closed)
    (asserts! (<= stacks-block-height (get deadline project)) err-project-closed)
    
    ;; Transfer funds from backer to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update project funding
    (map-set projects project-id
      (merge project { total-funded: new-total })
    )
    
    ;; Update backer record
    (map-set project-backers
      { project-id: project-id, backer: tx-sender }
      {
        amount: (+ (get amount existing-backing) amount),
        tokens-issued: (+ (get tokens-issued existing-backing) tokens-to-issue),
        backed-at: stacks-block-height
      }
    )
    
    ;; Issue research tokens
    (map-set research-tokens
      { project-id: project-id, holder: tx-sender }
      (+ (default-to u0 (map-get? research-tokens { project-id: project-id, holder: tx-sender })) tokens-to-issue)
    )
    
    (map-set backer-projects { backer: tx-sender, project-id: project-id } true)
    
    ;; Check if funding goal is met
    (if (>= new-total (get funding-goal project))
      (begin
        (map-set projects project-id (merge project { status: status-funded, total-funded: new-total }))
        (map-set project-budgets { project-id: project-id } {
          total-allocated: new-total,
          total-spent: u0,
          available: new-total
        })
      )
      true
    )
    
    (ok tokens-to-issue)
  )
)

;; Complete a milestone
(define-public (complete-milestone (project-id uint) (milestone-id uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) err-not-found))
      (milestone (unwrap! (map-get? project-milestones { project-id: project-id, milestone-id: milestone-id }) err-not-found))
    )
    (asserts! (is-eq (get researcher project) tx-sender) err-unauthorized)
    (asserts! (not (get completed milestone)) err-already-funded)
    
    (map-set project-milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone { 
        completed: true, 
        verified: true,
        completed-at: stacks-block-height 
      })
    )
    
    (map-set projects project-id
      (merge project { 
        completed-milestones: (+ (get completed-milestones project) u1)
      })
    )
    
    (ok true)
  )
)

;; Release funds for completed milestone
(define-public (release-milestone-funds (project-id uint) (milestone-id uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) err-not-found))
      (milestone (unwrap! (map-get? project-milestones { project-id: project-id, milestone-id: milestone-id }) err-not-found))
      (budget (unwrap! (map-get? project-budgets { project-id: project-id }) err-not-found))
      (release-amount (get funding-amount milestone))
    )
    (asserts! (is-eq (get researcher project) tx-sender) err-unauthorized)
    (asserts! (get verified milestone) err-milestone-incomplete)
    (asserts! (is-eq (get status project) status-funded) err-goal-not-met)
    (asserts! (>= (get available budget) release-amount) err-insufficient-balance)
    
    ;; Transfer funds to researcher
    (try! (as-contract (stx-transfer? release-amount tx-sender (get researcher project))))
    
    ;; Update budget
    (map-set project-budgets { project-id: project-id }
      {
        total-allocated: (get total-allocated budget),
        total-spent: (+ (get total-spent budget) release-amount),
        available: (- (get available budget) release-amount)
      }
    )
    
    (ok release-amount)
  )
)

;; Read-Only Functions

(define-read-only (get-project (project-id uint))
  (ok (map-get? projects project-id))
)

(define-read-only (get-milestone (project-id uint) (milestone-id uint))
  (ok (map-get? project-milestones { project-id: project-id, milestone-id: milestone-id }))
)

(define-read-only (get-backer-info (project-id uint) (backer principal))
  (ok (map-get? project-backers { project-id: project-id, backer: backer }))
)

(define-read-only (get-research-tokens (project-id uint) (holder principal))
  (ok (default-to u0 (map-get? research-tokens { project-id: project-id, holder: holder })))
)

(define-read-only (get-project-budget (project-id uint))
  (ok (map-get? project-budgets { project-id: project-id }))
)

(define-read-only (has-backed-project (backer principal) (project-id uint))
  (ok (default-to false (map-get? backer-projects { backer: backer, project-id: project-id })))
)

(define-read-only (get-current-project-id)
  (ok (var-get project-nonce))
)

;; Private Functions

(define-private (calculate-token-share (amount uint) (goal uint))
  (if (> goal u0)
    (/ (* amount u1000000) goal)
    u0
  )
)

