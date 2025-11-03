;; title: credential-issuer
;; version: 1.0.0
;; summary: Verifiable educational credential platform
;; description: Issues and manages educational credentials, degrees, certificates, and transcripts

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-credential-not-found (err u102))
(define-constant err-institution-not-found (err u103))
(define-constant err-already-revoked (err u104))
(define-constant err-invalid-credential (err u105))
(define-constant err-institution-exists (err u106))

;; Credential types
(define-constant type-degree u1)
(define-constant type-certificate u2)
(define-constant type-transcript u3)
(define-constant type-skill-badge u4)
(define-constant type-license u5)

;; data vars
(define-data-var next-credential-id uint u1)
(define-data-var next-institution-id uint u1)
(define-data-var total-credentials-issued uint u0)
(define-data-var total-institutions uint u0)

;; data maps
;; Registered institutions
(define-map institutions
  { institution-id: uint }
  {
    admin: principal,
    name: (string-ascii 128),
    country: (string-ascii 64),
    verified: bool,
    registered-at: uint,
    total-issued: uint
  }
)

;; Educational credentials
(define-map credentials
  { credential-id: uint }
  {
    holder: principal,
    institution-id: uint,
    credential-type: uint,
    title: (string-ascii 128),
    field-of-study: (string-ascii 64),
    issue-date: uint,
    completion-date: uint,
    grade: (string-ascii 16),
    metadata-uri: (string-ascii 256),
    revoked: bool
  }
)

;; Credential verification records
(define-map verification-records
  { credential-id: uint }
  {
    verification-count: uint,
    last-verified-at: uint,
    last-verified-by: principal
  }
)

;; Course completion records
(define-map course-completions
  { credential-id: uint, course-index: uint }
  {
    course-name: (string-ascii 128),
    course-code: (string-ascii 32),
    credits: uint,
    grade: (string-ascii 16),
    completion-date: uint
  }
)

;; Revocation records
(define-map revocation-records
  { credential-id: uint }
  {
    revoked-by: principal,
    revoked-at: uint,
    reason: (string-ascii 256)
  }
)

;; Holder credentials index
(define-map holder-credentials
  { holder: principal, index: uint }
  {
    credential-id: uint
  }
)

;; Holder credential count
(define-map holder-stats
  { holder: principal }
  {
    total-credentials: uint,
    active-credentials: uint
  }
)

;; Institution admin mapping
(define-map institution-admins
  { admin: principal }
  {
    institution-id: uint
  }
)

;; public functions

;; Register a new educational institution
(define-public (register-institution
  (name (string-ascii 128))
  (country (string-ascii 64))
)
  (let
    (
      (institution-id (var-get next-institution-id))
      (caller tx-sender)
    )
    (asserts! (is-none (map-get? institution-admins { admin: caller })) err-institution-exists)
    
    (map-set institutions
      { institution-id: institution-id }
      {
        admin: caller,
        name: name,
        country: country,
        verified: false,
        registered-at: stacks-block-height,
        total-issued: u0
      }
    )
    
    (map-set institution-admins
      { admin: caller }
      { institution-id: institution-id }
    )
    
    (var-set next-institution-id (+ institution-id u1))
    (var-set total-institutions (+ (var-get total-institutions) u1))
    
    (ok institution-id)
  )
)

;; Verify institution (contract owner only)
(define-public (verify-institution (institution-id uint))
  (let
    (
      (institution (unwrap! (map-get? institutions { institution-id: institution-id }) err-institution-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set institutions
      { institution-id: institution-id }
      (merge institution { verified: true })
    )
    
    (ok true)
  )
)

;; Issue a new credential
(define-public (issue-credential
  (holder principal)
  (credential-type uint)
  (title (string-ascii 128))
  (field-of-study (string-ascii 64))
  (completion-date uint)
  (grade (string-ascii 16))
  (metadata-uri (string-ascii 256))
)
  (let
    (
      (credential-id (var-get next-credential-id))
      (caller tx-sender)
      (institution-mapping (unwrap! (map-get? institution-admins { admin: caller }) err-not-authorized))
      (institution-id (get institution-id institution-mapping))
      (institution (unwrap! (map-get? institutions { institution-id: institution-id }) err-institution-not-found))
      (holder-stat (default-to { total-credentials: u0, active-credentials: u0 }
        (map-get? holder-stats { holder: holder })))
    )
    (asserts! (get verified institution) err-not-authorized)
    
    ;; Issue credential
    (map-set credentials
      { credential-id: credential-id }
      {
        holder: holder,
        institution-id: institution-id,
        credential-type: credential-type,
        title: title,
        field-of-study: field-of-study,
        issue-date: stacks-block-height,
        completion-date: completion-date,
        grade: grade,
        metadata-uri: metadata-uri,
        revoked: false
      }
    )
    
    ;; Initialize verification record
    (map-set verification-records
      { credential-id: credential-id }
      {
        verification-count: u0,
        last-verified-at: u0,
        last-verified-by: caller
      }
    )
    
    ;; Update holder index
    (map-set holder-credentials
      { holder: holder, index: (get total-credentials holder-stat) }
      { credential-id: credential-id }
    )
    
    ;; Update holder stats
    (map-set holder-stats
      { holder: holder }
      {
        total-credentials: (+ (get total-credentials holder-stat) u1),
        active-credentials: (+ (get active-credentials holder-stat) u1)
      }
    )
    
    ;; Update institution stats
    (map-set institutions
      { institution-id: institution-id }
      (merge institution { total-issued: (+ (get total-issued institution) u1) })
    )
    
    ;; Update global stats
    (var-set next-credential-id (+ credential-id u1))
    (var-set total-credentials-issued (+ (var-get total-credentials-issued) u1))
    
    (ok credential-id)
  )
)

;; Add course completion record
(define-public (add-course-completion
  (credential-id uint)
  (course-index uint)
  (course-name (string-ascii 128))
  (course-code (string-ascii 32))
  (credits uint)
  (grade (string-ascii 16))
  (completion-date uint)
)
  (let
    (
      (credential (unwrap! (map-get? credentials { credential-id: credential-id }) err-credential-not-found))
      (caller tx-sender)
      (institution-mapping (unwrap! (map-get? institution-admins { admin: caller }) err-not-authorized))
    )
    (asserts! (is-eq (get institution-id credential) (get institution-id institution-mapping)) err-not-authorized)
    
    (map-set course-completions
      { credential-id: credential-id, course-index: course-index }
      {
        course-name: course-name,
        course-code: course-code,
        credits: credits,
        grade: grade,
        completion-date: completion-date
      }
    )
    
    (ok true)
  )
)

;; Revoke a credential
(define-public (revoke-credential
  (credential-id uint)
  (reason (string-ascii 256))
)
  (let
    (
      (credential (unwrap! (map-get? credentials { credential-id: credential-id }) err-credential-not-found))
      (caller tx-sender)
      (institution-mapping (unwrap! (map-get? institution-admins { admin: caller }) err-not-authorized))
      (holder-stat (unwrap! (map-get? holder-stats { holder: (get holder credential) }) err-credential-not-found))
    )
    (asserts! (is-eq (get institution-id credential) (get institution-id institution-mapping)) err-not-authorized)
    (asserts! (not (get revoked credential)) err-already-revoked)
    
    ;; Mark as revoked
    (map-set credentials
      { credential-id: credential-id }
      (merge credential { revoked: true })
    )
    
    ;; Record revocation
    (map-set revocation-records
      { credential-id: credential-id }
      {
        revoked-by: caller,
        revoked-at: stacks-block-height,
        reason: reason
      }
    )
    
    ;; Update holder stats
    (map-set holder-stats
      { holder: (get holder credential) }
      (merge holder-stat {
        active-credentials: (- (get active-credentials holder-stat) u1)
      })
    )
    
    (ok true)
  )
)

;; Verify credential (anyone can verify)
(define-public (verify-credential (credential-id uint))
  (let
    (
      (credential (unwrap! (map-get? credentials { credential-id: credential-id }) err-credential-not-found))
      (verification (unwrap! (map-get? verification-records { credential-id: credential-id }) err-credential-not-found))
      (caller tx-sender)
    )
    (map-set verification-records
      { credential-id: credential-id }
      {
        verification-count: (+ (get verification-count verification) u1),
        last-verified-at: stacks-block-height,
        last-verified-by: caller
      }
    )
    
    (ok (not (get revoked credential)))
  )
)

;; Update credential metadata
(define-public (update-credential-metadata
  (credential-id uint)
  (new-metadata-uri (string-ascii 256))
)
  (let
    (
      (credential (unwrap! (map-get? credentials { credential-id: credential-id }) err-credential-not-found))
      (caller tx-sender)
      (institution-mapping (unwrap! (map-get? institution-admins { admin: caller }) err-not-authorized))
    )
    (asserts! (is-eq (get institution-id credential) (get institution-id institution-mapping)) err-not-authorized)
    
    (map-set credentials
      { credential-id: credential-id }
      (merge credential { metadata-uri: new-metadata-uri })
    )
    
    (ok true)
  )
)

;; read only functions

;; Get credential information
(define-read-only (get-credential (credential-id uint))
  (ok (map-get? credentials { credential-id: credential-id }))
)

;; Get institution information
(define-read-only (get-institution (institution-id uint))
  (ok (map-get? institutions { institution-id: institution-id }))
)

;; Get verification record
(define-read-only (get-verification-record (credential-id uint))
  (ok (map-get? verification-records { credential-id: credential-id }))
)

;; Get course completion
(define-read-only (get-course-completion (credential-id uint) (course-index uint))
  (ok (map-get? course-completions { credential-id: credential-id, course-index: course-index }))
)

;; Get revocation record
(define-read-only (get-revocation-record (credential-id uint))
  (ok (map-get? revocation-records { credential-id: credential-id }))
)

;; Check if credential is valid
(define-read-only (is-credential-valid (credential-id uint))
  (match (map-get? credentials { credential-id: credential-id })
    credential (ok (not (get revoked credential)))
    (ok false)
  )
)

;; Get holder stats
(define-read-only (get-holder-stats (holder principal))
  (ok (map-get? holder-stats { holder: holder }))
)

;; Get holder credential by index
(define-read-only (get-holder-credential (holder principal) (index uint))
  (ok (map-get? holder-credentials { holder: holder, index: index }))
)

;; Get platform stats
(define-read-only (get-platform-stats)
  (ok {
    total-credentials: (var-get total-credentials-issued),
    total-institutions: (var-get total-institutions),
    next-credential-id: (var-get next-credential-id),
    next-institution-id: (var-get next-institution-id)
  })
)

;; Get institution for admin
(define-read-only (get-admin-institution (admin principal))
  (ok (map-get? institution-admins { admin: admin }))
)
