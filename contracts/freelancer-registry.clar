;; Freelancer Registry Contract
;; Manages freelancer profiles, skills verification, and reputation systems

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u500))
(define-constant err-profile-not-found (err u501))
(define-constant err-already-registered (err u502))
(define-constant err-invalid-skill (err u503))
(define-constant err-insufficient-stake (err u504))
(define-constant err-endorsement-exists (err u505))
(define-constant err-cannot-endorse-self (err u506))
(define-constant err-invalid-rating (err u507))

;; Skill categories
(define-constant skill-tech u1)
(define-constant skill-design u2)
(define-constant skill-business u3)
(define-constant skill-writing u4)
(define-constant skill-marketing u5)

;; Reputation thresholds
(define-constant reputation-bronze u50)
(define-constant reputation-silver u150)
(define-constant reputation-gold u300)
(define-constant reputation-platinum u500)

;; Data variables
(define-data-var total-freelancers uint u0)
(define-data-var total-skills uint u0)
(define-data-var endorsement-stake-required uint u10000) ;; 0.01 STX
(define-data-var min-reputation-for-arbitration uint u200)

;; Data maps
(define-map freelancer-profiles principal {
    username: (string-ascii 32),
    bio: (string-ascii 256),
    location: (string-ascii 64),
    hourly-rate: uint,
    availability: bool,
    total-earned: uint,
    projects-completed: uint,
    average-rating: uint,
    reputation-score: uint,
    registration-date: uint,
    last-active: uint,
    verified: bool
})

(define-map freelancer-skills {freelancer: principal, skill-id: uint} {
    skill-category: uint,
    skill-name: (string-ascii 64),
    experience-years: uint,
    proficiency-level: uint, ;; 1-5 scale
    endorsements: uint,
    verified: bool,
    added-date: uint
})

(define-map skill-endorsements {endorser: principal, freelancer: principal, skill-id: uint} {
    endorsement-weight: uint,
    stake-amount: uint,
    endorsement-date: uint,
    active: bool
})

(define-map project-reviews {reviewer: principal, freelancer: principal, project-id: uint} {
    quality-rating: uint,
    communication-rating: uint,
    timeliness-rating: uint,
    professionalism-rating: uint,
    overall-rating: uint,
    review-text: (string-ascii 256),
    review-date: uint,
    verified: bool
})

(define-map freelancer-certifications principal {
    certifications: (list 10 {
        cert-name: (string-ascii 64),
        issuer: (string-ascii 64),
        issue-date: uint,
        expiry-date: (optional uint),
        verification-url: (string-ascii 128),
        verified: bool
    })
})

(define-map portfolio-items {freelancer: principal, item-id: uint} {
    title: (string-ascii 64),
    description: (string-ascii 256),
    project-url: (string-ascii 128),
    technologies: (list 5 (string-ascii 32)),
    category: uint,
    completion-date: uint,
    client-feedback: (optional (string-ascii 256)),
    featured: bool
})

(define-map freelancer-stats principal {
    response-time: uint, ;; average in minutes
    completion-rate: uint, ;; percentage
    repeat-clients: uint,
    dispute-count: uint,
    arbitration-wins: uint,
    arbitration-losses: uint,
    last-updated: uint
})

(define-map skill-validators principal {
    validator-reputation: uint,
    total-validations: uint,
    successful-validations: uint,
    validation-accuracy: uint,
    stake-locked: uint,
    active: bool
})

;; Read-only functions
(define-read-only (get-freelancer-profile (freelancer principal))
    (map-get? freelancer-profiles freelancer)
)

(define-read-only (get-freelancer-skill (freelancer principal) (skill-id uint))
    (map-get? freelancer-skills {freelancer: freelancer, skill-id: skill-id})
)

(define-read-only (get-skill-endorsement (endorser principal) (freelancer principal) (skill-id uint))
    (map-get? skill-endorsements {endorser: endorser, freelancer: freelancer, skill-id: skill-id})
)

(define-read-only (get-project-review (reviewer principal) (freelancer principal) (project-id uint))
    (map-get? project-reviews {reviewer: reviewer, freelancer: freelancer, project-id: project-id})
)

(define-read-only (get-freelancer-stats (freelancer principal))
    (map-get? freelancer-stats freelancer)
)

(define-read-only (get-portfolio-item (freelancer principal) (item-id uint))
    (map-get? portfolio-items {freelancer: freelancer, item-id: item-id})
)

(define-read-only (calculate-reputation-tier (reputation-score uint))
    (if (>= reputation-score reputation-platinum)
        "Platinum"
        (if (>= reputation-score reputation-gold)
            "Gold"
            (if (>= reputation-score reputation-silver)
                "Silver"
                (if (>= reputation-score reputation-bronze)
                    "Bronze"
                    "Newcomer"
                )
            )
        )
    )
)

(define-read-only (is-eligible-for-arbitration (freelancer principal))
    (match (map-get? freelancer-profiles freelancer)
        profile
        (>= (get reputation-score profile) (var-get min-reputation-for-arbitration))
        false
    )
)

(define-read-only (get-freelancer-search-score (freelancer principal))
    (match (map-get? freelancer-profiles freelancer)
        profile
        (let (
            (reputation (get reputation-score profile))
            (rating (get average-rating profile))
            (stats (default-to 
                {response-time: u60, completion-rate: u100, repeat-clients: u0, dispute-count: u0, 
                 arbitration-wins: u0, arbitration-losses: u0, last-updated: u0}
                (map-get? freelancer-stats freelancer)
            ))
            (completion-rate (get completion-rate stats))
            (availability-bonus (if (get availability profile) u50 u0))
        )
            (+ reputation (* rating u10) completion-rate availability-bonus)
        )
        u0
    )
)

;; Public functions
(define-public (register-freelancer 
    (username (string-ascii 32))
    (bio (string-ascii 256))
    (location (string-ascii 64))
    (hourly-rate uint)
)
    (begin
        (asserts! (is-none (map-get? freelancer-profiles tx-sender)) (err err-already-registered))
        (asserts! (> hourly-rate u0) (err err-invalid-skill))
        
        ;; Create freelancer profile
        (map-set freelancer-profiles tx-sender {
            username: username,
            bio: bio,
            location: location,
            hourly-rate: hourly-rate,
            availability: true,
            total-earned: u0,
            projects-completed: u0,
            average-rating: u0,
            reputation-score: u10, ;; Starting reputation
            registration-date: stacks-block-height,
            last-active: stacks-block-height,
            verified: false
        })
        
        ;; Initialize stats
        (map-set freelancer-stats tx-sender {
            response-time: u60,
            completion-rate: u100,
            repeat-clients: u0,
            dispute-count: u0,
            arbitration-wins: u0,
            arbitration-losses: u0,
            last-updated: stacks-block-height
        })
        
        ;; Update total count
        (var-set total-freelancers (+ (var-get total-freelancers) u1))
        (ok true)
    )
)

(define-public (update-profile 
    (bio (string-ascii 256))
    (location (string-ascii 64))
    (hourly-rate uint)
    (availability bool)
)
    (match (map-get? freelancer-profiles tx-sender)
        profile
        (begin
            (asserts! (> hourly-rate u0) (err err-invalid-skill))
            
            (map-set freelancer-profiles tx-sender (merge profile {
                bio: bio,
                location: location,
                hourly-rate: hourly-rate,
                availability: availability,
                last-active: stacks-block-height
            }))
            (ok true)
        )
        (err err-profile-not-found)
    )
)

(define-public (add-skill 
    (skill-id uint)
    (skill-category uint)
    (skill-name (string-ascii 64))
    (experience-years uint)
    (proficiency-level uint)
)
    (begin
        (asserts! (is-some (map-get? freelancer-profiles tx-sender)) (err err-profile-not-found))
        (asserts! (<= skill-category skill-marketing) (err err-invalid-skill))
        (asserts! (and (>= proficiency-level u1) (<= proficiency-level u5)) (err err-invalid-skill))
        (asserts! (is-none (map-get? freelancer-skills {freelancer: tx-sender, skill-id: skill-id})) (err err-invalid-skill))
        
        (map-set freelancer-skills {freelancer: tx-sender, skill-id: skill-id} {
            skill-category: skill-category,
            skill-name: skill-name,
            experience-years: experience-years,
            proficiency-level: proficiency-level,
            endorsements: u0,
            verified: false,
            added-date: stacks-block-height
        })
        
        (var-set total-skills (+ (var-get total-skills) u1))
        (ok true)
    )
)

(define-public (endorse-skill 
    (freelancer principal)
    (skill-id uint)
    (endorsement-weight uint)
)
    (let (
        (stake-amount (var-get endorsement-stake-required))
        (endorsement-key {endorser: tx-sender, freelancer: freelancer, skill-id: skill-id})
    )
        (asserts! (not (is-eq tx-sender freelancer)) (err err-cannot-endorse-self))
        (asserts! (is-some (map-get? freelancer-profiles tx-sender)) (err err-profile-not-found))
        (asserts! (is-some (map-get? freelancer-skills {freelancer: freelancer, skill-id: skill-id})) (err err-invalid-skill))
        (asserts! (is-none (map-get? skill-endorsements endorsement-key)) (err err-endorsement-exists))
        (asserts! (and (>= endorsement-weight u1) (<= endorsement-weight u5)) (err err-invalid-rating))
        
        ;; Record endorsement
        (map-set skill-endorsements endorsement-key {
            endorsement-weight: endorsement-weight,
            stake-amount: stake-amount,
            endorsement-date: stacks-block-height,
            active: true
        })
        
        ;; Update skill endorsement count
        (match (map-get? freelancer-skills {freelancer: freelancer, skill-id: skill-id})
            skill
            (map-set freelancer-skills {freelancer: freelancer, skill-id: skill-id} 
                (merge skill {endorsements: (+ (get endorsements skill) u1)})
            )
            false
        )
        
        (ok true)
    )
)

(define-public (submit-project-review
    (freelancer principal)
    (project-id uint)
    (quality-rating uint)
    (communication-rating uint)
    (timeliness-rating uint)
    (professionalism-rating uint)
    (review-text (string-ascii 256))
)
    (let (
        (overall-rating (/ (+ quality-rating communication-rating timeliness-rating professionalism-rating) u4))
        (review-key {reviewer: tx-sender, freelancer: freelancer, project-id: project-id})
    )
        (asserts! (is-some (map-get? freelancer-profiles freelancer)) (err err-profile-not-found))
        (asserts! (and (>= quality-rating u1) (<= quality-rating u10)) (err err-invalid-rating))
        (asserts! (and (>= communication-rating u1) (<= communication-rating u10)) (err err-invalid-rating))
        (asserts! (and (>= timeliness-rating u1) (<= timeliness-rating u10)) (err err-invalid-rating))
        (asserts! (and (>= professionalism-rating u1) (<= professionalism-rating u10)) (err err-invalid-rating))
        
        ;; Record review
        (map-set project-reviews review-key {
            quality-rating: quality-rating,
            communication-rating: communication-rating,
            timeliness-rating: timeliness-rating,
            professionalism-rating: professionalism-rating,
            overall-rating: overall-rating,
            review-text: review-text,
            review-date: stacks-block-height,
            verified: false
        })
        
        ;; Update freelancer stats
        (update-freelancer-ratings freelancer overall-rating)
        (ok overall-rating)
    )
)

(define-public (add-portfolio-item
    (item-id uint)
    (title (string-ascii 64))
    (description (string-ascii 256))
    (project-url (string-ascii 128))
    (technologies (list 5 (string-ascii 32)))
    (category uint)
    (completion-date uint)
)
    (begin
        (asserts! (is-some (map-get? freelancer-profiles tx-sender)) (err err-profile-not-found))
        (asserts! (<= category skill-marketing) (err err-invalid-skill))
        
        (map-set portfolio-items {freelancer: tx-sender, item-id: item-id} {
            title: title,
            description: description,
            project-url: project-url,
            technologies: technologies,
            category: category,
            completion-date: completion-date,
            client-feedback: none,
            featured: false
        })
        (ok true)
    )
)

(define-public (update-project-completion 
    (freelancer principal)
    (project-value uint)
    (completion-successful bool)
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
        
        (match (map-get? freelancer-profiles freelancer)
            profile
            (let (
                (new-completed (+ (get projects-completed profile) u1))
                (new-earned (+ (get total-earned profile) project-value))
                (reputation-bonus (if completion-successful u5 u0))
                (new-reputation (+ (get reputation-score profile) reputation-bonus))
            )
                (map-set freelancer-profiles freelancer (merge profile {
                    projects-completed: new-completed,
                    total-earned: new-earned,
                    reputation-score: new-reputation,
                    last-active: stacks-block-height
                }))
                (ok true)
            )
            (err err-profile-not-found)
        )
    )
)

(define-public (verify-freelancer (freelancer principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) (err err-unauthorized))
        
        (match (map-get? freelancer-profiles freelancer)
            profile
            (begin
                (map-set freelancer-profiles freelancer (merge profile {
                    verified: true,
                    reputation-score: (+ (get reputation-score profile) u20)
                }))
                (ok true)
            )
            (err err-profile-not-found)
        )
    )
)

;; Private helper functions
(define-private (update-freelancer-ratings (freelancer principal) (new-rating uint))
    (match (map-get? freelancer-profiles freelancer)
        profile
        (let (
            (current-rating (get average-rating profile))
            (projects-completed (get projects-completed profile))
            (updated-rating (if (is-eq current-rating u0)
                new-rating
                (/ (+ (* current-rating projects-completed) new-rating) (+ projects-completed u1))
            ))
        )
            (map-set freelancer-profiles freelancer (merge profile {
                average-rating: updated-rating
            }))
            true
        )
        false
    )
)

(define-private (calculate-skill-verification-score (endorsements uint) (proficiency uint))
    (let (
        (endorsement-score (* endorsements u10))
        (proficiency-score (* proficiency u5))
    )
        (+ endorsement-score proficiency-score)
    )
)

;; title: freelancer-registry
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

