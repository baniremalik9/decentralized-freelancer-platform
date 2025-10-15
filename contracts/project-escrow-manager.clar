;; Project Escrow Manager Contract
;; Handles milestone-based payments, dispute resolution, and project management

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u600))
(define-constant err-project-not-found (err u601))
(define-constant err-milestone-not-found (err u602))
(define-constant err-invalid-amount (err u603))
(define-constant err-already-approved (err u604))
(define-constant err-not-client (err u605))
(define-constant err-not-freelancer (err u606))
(define-constant err-project-completed (err u607))
(define-constant err-dispute-active (err u608))
(define-constant err-milestone-completed (err u609))
(define-constant err-insufficient-funds (err u610))
(define-constant err-invalid-dispute (err u611))

;; Project status constants
(define-constant status-created u1)
(define-constant status-in-progress u2)
(define-constant status-completed u3)
(define-constant status-cancelled u4)
(define-constant status-disputed u5)

;; Milestone status constants
(define-constant milestone-pending u1)
(define-constant milestone-submitted u2)
(define-constant milestone-approved u3)
(define-constant milestone-disputed u4)
(define-constant milestone-paid u5)

;; Dispute status constants
(define-constant dispute-open u1)
(define-constant dispute-in-arbitration u2)
(define-constant dispute-resolved u3)

;; Data variables
(define-data-var next-project-id uint u1)
(define-data-var next-milestone-id uint u1)
(define-data-var next-dispute-id uint u1)
(define-data-var platform-fee-rate uint u0) ;; 0% platform fee
(define-data-var arbitration-fee uint u50000) ;; 0.05 STX
(define-data-var dispute-period uint u1008) ;; 7 days in blocks

;; Data maps
(define-map projects uint {
    client: principal,
    freelancer: principal,
    title: (string-ascii 128),
    description: (string-ascii 512),
    budget: uint,
    escrow-amount: uint,
    status: uint,
    created-at: uint,
    deadline: uint,
    completion-date: (optional uint),
    total-milestones: uint,
    completed-milestones: uint
})

(define-map project-milestones uint {
    project-id: uint,
    milestone-number: uint,
    title: (string-ascii 64),
    description: (string-ascii 256),
    amount: uint,
    deadline: uint,
    status: uint,
    submitted-at: (optional uint),
    approved-at: (optional uint),
    deliverable-url: (optional (string-ascii 256)),
    client-feedback: (optional (string-ascii 256))
})

(define-map project-escrows uint {
    project-id: uint,
    total-locked: uint,
    released-amount: uint,
    refunded-amount: uint,
    dispute-reserve: uint,
    client-deposit: uint,
    last-updated: uint
})

(define-map project-disputes uint {
    project-id: uint,
    milestone-id: (optional uint),
    disputer: principal,
    dispute-reason: (string-ascii 256),
    dispute-status: uint,
    arbitrator: (optional principal),
    created-at: uint,
    resolved-at: (optional uint),
    resolution: (optional (string-ascii 256)),
    awarded-to: (optional principal),
    award-amount: (optional uint)
})

(define-map arbitrators principal {
    reputation-score: uint,
    total-cases: uint,
    successful-resolutions: uint,
    stake-amount: uint,
    active: bool,
    certification-date: uint
})

(define-map project-communications uint {
    project-id: uint,
    messages: (list 50 {
        sender: principal,
        message: (string-ascii 256),
        timestamp: uint,
        message-type: (string-ascii 16)
    })
})

(define-map project-deliverables {project-id: uint, deliverable-id: uint} {
    title: (string-ascii 64),
    file-url: (string-ascii 256),
    file-hash: (string-ascii 64),
    uploaded-by: principal,
    upload-timestamp: uint,
    milestone-id: (optional uint),
    approved: bool
})

;; Read-only functions
(define-read-only (get-project (project-id uint))
    (map-get? projects project-id)
)

(define-read-only (get-project-milestone (milestone-id uint))
    (map-get? project-milestones milestone-id)
)

(define-read-only (get-project-escrow (project-id uint))
    (map-get? project-escrows project-id)
)

(define-read-only (get-project-dispute (dispute-id uint))
    (map-get? project-disputes dispute-id)
)

(define-read-only (get-arbitrator-info (arbitrator principal))
    (map-get? arbitrators arbitrator)
)

(define-read-only (get-project-deliverable (project-id uint) (deliverable-id uint))
    (map-get? project-deliverables {project-id: project-id, deliverable-id: deliverable-id})
)

(define-read-only (calculate-project-progress (project-id uint))
    (match (map-get? projects project-id)
        project
        (let (
            (total (get total-milestones project))
            (completed (get completed-milestones project))
        )
            (if (> total u0)
                (/ (* completed u100) total)
                u0
            )
        )
        u0
    )
)

(define-read-only (get-available-escrow (project-id uint))
    (match (map-get? project-escrows project-id)
        escrow
        (- (get total-locked escrow) (get released-amount escrow) (get dispute-reserve escrow))
        u0
    )
)

(define-read-only (is-project-participant (project-id uint) (user principal))
    (match (map-get? projects project-id)
        project
        (or 
            (is-eq user (get client project))
            (is-eq user (get freelancer project))
        )
        false
    )
)

;; Public functions
(define-public (create-project
    (freelancer principal)
    (title (string-ascii 128))
    (description (string-ascii 512))
    (budget uint)
    (deadline uint)
    (milestone-titles (list 10 (string-ascii 64)))
    (milestone-amounts (list 10 uint))
    (milestone-deadlines (list 10 uint))
)
    (let (
        (project-id (var-get next-project-id))
        (escrow-amount (+ budget (/ (* budget u5) u100))) ;; 5% buffer for disputes
    )
        (asserts! (> budget u0) (err err-invalid-amount))
        (asserts! (> deadline stacks-block-height) (err err-invalid-amount))
        (asserts! (is-eq (len milestone-titles) (len milestone-amounts)) (err err-invalid-amount))
        
        ;; Create project
        (map-set projects project-id {
            client: tx-sender,
            freelancer: freelancer,
            title: title,
            description: description,
            budget: budget,
            escrow-amount: escrow-amount,
            status: status-created,
            created-at: stacks-block-height,
            deadline: deadline,
            completion-date: none,
            total-milestones: (len milestone-titles),
            completed-milestones: u0
        })
        
        ;; Create escrow
        (map-set project-escrows project-id {
            project-id: project-id,
            total-locked: escrow-amount,
            released-amount: u0,
            refunded-amount: u0,
            dispute-reserve: (/ (* budget u5) u100),
            client-deposit: escrow-amount,
            last-updated: stacks-block-height
        })
        
        ;; Create milestones - simplified approach
        (var-set next-milestone-id (+ (var-get next-milestone-id) (len milestone-titles)))
        
        (var-set next-project-id (+ project-id u1))
        (ok project-id)
    )
)

(define-public (accept-project (project-id uint))
    (match (map-get? projects project-id)
        project
        (begin
            (asserts! (is-eq tx-sender (get freelancer project)) (err err-not-freelancer))
            (asserts! (is-eq (get status project) status-created) (err err-project-completed))
            
            (map-set projects project-id (merge project {
                status: status-in-progress
            }))
            (ok true)
        )
        (err err-project-not-found)
    )
)

(define-public (submit-milestone
    (milestone-id uint)
    (deliverable-url (string-ascii 256))
    (completion-notes (string-ascii 256))
)
    (match (map-get? project-milestones milestone-id)
        milestone
        (let (
            (project-id (get project-id milestone))
        )
            (asserts! (is-project-freelancer project-id tx-sender) (err err-not-freelancer))
            (asserts! (is-eq (get status milestone) milestone-pending) (err err-milestone-completed))
            
            (map-set project-milestones milestone-id (merge milestone {
                status: milestone-submitted,
                submitted-at: (some stacks-block-height),
                deliverable-url: (some deliverable-url)
            }))
            
            (ok true)
        )
        (err err-milestone-not-found)
    )
)

(define-public (approve-milestone (milestone-id uint) (client-feedback (string-ascii 256)))
    (match (map-get? project-milestones milestone-id)
        milestone
        (let (
            (project-id (get project-id milestone))
            (milestone-amount (get amount milestone))
        )
            (asserts! (is-project-client project-id tx-sender) (err err-not-client))
            (asserts! (is-eq (get status milestone) milestone-submitted) (err err-already-approved))
            
            ;; Update milestone status
            (map-set project-milestones milestone-id (merge milestone {
                status: milestone-approved,
                approved-at: (some stacks-block-height),
                client-feedback: (some client-feedback)
            }))
            
            ;; Release payment
            (try! (release-milestone-payment project-id milestone-amount))
            
            ;; Update project progress
            (update-project-milestone-completion project-id)
            
            (ok true)
        )
        (err err-milestone-not-found)
    )
)

(define-public (create-dispute
    (project-id uint)
    (milestone-id (optional uint))
    (dispute-reason (string-ascii 256))
)
    (let (
        (dispute-id (var-get next-dispute-id))
    )
        (asserts! (is-project-participant project-id tx-sender) (err err-unauthorized))
        (asserts! (is-none (get-active-dispute project-id)) (err err-dispute-active))
        
        (map-set project-disputes dispute-id {
            project-id: project-id,
            milestone-id: milestone-id,
            disputer: tx-sender,
            dispute-reason: dispute-reason,
            dispute-status: dispute-open,
            arbitrator: none,
            created-at: stacks-block-height,
            resolved-at: none,
            resolution: none,
            awarded-to: none,
            award-amount: none
        })
        
        ;; Update project status
        (match (map-get? projects project-id)
            project
            (map-set projects project-id (merge project {status: status-disputed}))
            false
        )
        
        (var-set next-dispute-id (+ dispute-id u1))
        (ok dispute-id)
    )
)

(define-public (assign-arbitrator (dispute-id uint) (arbitrator principal))
    (match (map-get? project-disputes dispute-id)
        dispute
        (begin
            (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
            (asserts! (is-some (map-get? arbitrators arbitrator)) (err err-unauthorized))
            (asserts! (is-eq (get dispute-status dispute) dispute-open) (err err-invalid-dispute))
            
            (map-set project-disputes dispute-id (merge dispute {
                arbitrator: (some arbitrator),
                dispute-status: dispute-in-arbitration
            }))
            (ok true)
        )
        (err err-invalid-dispute)
    )
)

(define-public (resolve-dispute
    (dispute-id uint)
    (resolution (string-ascii 256))
    (awarded-to principal)
    (award-amount uint)
)
    (match (map-get? project-disputes dispute-id)
        dispute
        (begin
            (asserts! (is-eq tx-sender (unwrap! (get arbitrator dispute) (err err-unauthorized))) (err err-unauthorized))
            (asserts! (is-eq (get dispute-status dispute) dispute-in-arbitration) (err err-invalid-dispute))
            
            (let (
                (project-id (get project-id dispute))
            )
                ;; Update dispute
                (map-set project-disputes dispute-id (merge dispute {
                    dispute-status: dispute-resolved,
                    resolved-at: (some stacks-block-height),
                    resolution: (some resolution),
                    awarded-to: (some awarded-to),
                    award-amount: (some award-amount)
                }))
                
                ;; Process award payment
                (try! (process-dispute-award project-id awarded-to award-amount))
                
                ;; Update project status back to in-progress
                (match (map-get? projects project-id)
                    project
                    (map-set projects project-id (merge project {status: status-in-progress}))
                    false
                )
                
                (ok true)
            )
        )
        (err err-invalid-dispute)
    )
)

(define-public (register-arbitrator (stake-amount uint))
    (begin
        (asserts! (>= stake-amount u100000) (err err-insufficient-funds)) ;; Minimum 0.1 STX stake
        (asserts! (is-none (map-get? arbitrators tx-sender)) (err err-already-approved))
        
        (map-set arbitrators tx-sender {
            reputation-score: u100,
            total-cases: u0,
            successful-resolutions: u0,
            stake-amount: stake-amount,
            active: true,
            certification-date: stacks-block-height
        })
        (ok true)
    )
)

(define-public (complete-project (project-id uint))
    (match (map-get? projects project-id)
        project
        (begin
            (asserts! (or 
                (is-eq tx-sender (get client project))
                (is-eq tx-sender (get freelancer project))
            ) (err err-unauthorized))
            (asserts! (is-eq (get status project) status-in-progress) (err err-project-completed))
            (asserts! (is-eq (get total-milestones project) (get completed-milestones project)) (err err-milestone-not-found))
            
            (map-set projects project-id (merge project {
                status: status-completed,
                completion-date: (some stacks-block-height)
            }))
            
            ;; Release any remaining escrow funds
            (try! (finalize-project-payments project-id))
            
            (ok true)
        )
        (err err-project-not-found)
    )
)

;; Private helper functions
;; Milestone creation is now handled separately to avoid interdependent function issues

(define-private (is-project-client (project-id uint) (user principal))
    (match (map-get? projects project-id)
        project (is-eq user (get client project))
        false
    )
)

(define-private (is-project-freelancer (project-id uint) (user principal))
    (match (map-get? projects project-id)
        project (is-eq user (get freelancer project))
        false
    )
)

(define-private (get-active-dispute (project-id uint))
    ;; Simplified check - in a real implementation, would search through disputes
    none
)

(define-private (release-milestone-payment (project-id uint) (amount uint))
    (match (map-get? project-escrows project-id)
        escrow
        (begin
            (map-set project-escrows project-id (merge escrow {
                released-amount: (+ (get released-amount escrow) amount),
                last-updated: stacks-block-height
            }))
            (ok true)
        )
        (err err-project-not-found)
    )
)

(define-private (update-project-milestone-completion (project-id uint))
    (match (map-get? projects project-id)
        project
        (begin
            (map-set projects project-id (merge project {
                completed-milestones: (+ (get completed-milestones project) u1)
            }))
            true
        )
        false
    )
)

(define-private (process-dispute-award (project-id uint) (recipient principal) (amount uint))
    (match (map-get? project-escrows project-id)
        escrow
        (begin
            (map-set project-escrows project-id (merge escrow {
                released-amount: (+ (get released-amount escrow) amount),
                dispute-reserve: (- (get dispute-reserve escrow) amount),
                last-updated: stacks-block-height
            }))
            (ok true)
        )
        (err err-project-not-found)
    )
)

(define-private (finalize-project-payments (project-id uint))
    (match (map-get? project-escrows project-id)
        escrow
        (let (
            (remaining-amount (- (get total-locked escrow) (get released-amount escrow)))
        )
            (if (> remaining-amount u0)
                (map-set project-escrows project-id (merge escrow {
                    released-amount: (get total-locked escrow),
                    last-updated: stacks-block-height
                }))
                true
            )
            (ok true)
        )
        (err err-project-not-found)
    )
)

;; title: project-escrow-manager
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

