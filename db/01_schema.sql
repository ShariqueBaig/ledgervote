/* =====================================================================
   LedgerVote — 01_schema.sql
   Azure SQL Database (free offer, serverless)

   Tables
     Elections      updatable LEDGER table  (every change is hashed + kept in history)
     Candidates     updatable LEDGER table  (FK -> Elections)
     Voters         normal table            (voter roll, PII, may be corrected)
     VoterTokens    normal table            (FK -> Elections, Voters; one-time code HASH only)
     Participation  APPEND-ONLY LEDGER      (FK -> Elections, Voters; UNIQUE = one vote per voter)
     Ballots        APPEND-ONLY LEDGER      (FK -> Elections, Candidates; no voter column; see README for the limit)
     LedgerDigests  APPEND-ONLY LEDGER      (database digests used to verify integrity later)
   ===================================================================== */

CREATE TABLE dbo.Elections
(
    ElectionId   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Elections PRIMARY KEY,
    Title        NVARCHAR(120)  NOT NULL,
    Description  NVARCHAR(600)  NULL,
    OpensAt      DATETIME2(0)   NOT NULL,           -- UTC
    ClosesAt     DATETIME2(0)   NOT NULL,           -- UTC
    Status       VARCHAR(10)    NOT NULL CONSTRAINT DF_Elections_Status DEFAULT ('Draft'),
    CreatedAt    DATETIME2(0)   NOT NULL CONSTRAINT DF_Elections_CreatedAt DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT CK_Elections_Status CHECK (Status IN ('Draft', 'Open', 'Closed')),
    CONSTRAINT CK_Elections_Window CHECK (ClosesAt > OpensAt)
)
WITH (SYSTEM_VERSIONING = ON (HISTORY_TABLE = dbo.Elections_History), LEDGER = ON);
GO

CREATE TABLE dbo.Candidates
(
    CandidateId  INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Candidates PRIMARY KEY,
    ElectionId   INT            NOT NULL CONSTRAINT FK_Candidates_Elections REFERENCES dbo.Elections (ElectionId),
    FullName     NVARCHAR(80)   NOT NULL,
    Program      NVARCHAR(40)   NULL,
    Slogan       NVARCHAR(120)  NULL,
    Manifesto    NVARCHAR(800)  NULL,
    CONSTRAINT UQ_Candidates_Id_Election UNIQUE (CandidateId, ElectionId)   -- lets Ballots FK on (CandidateId, ElectionId)
)
WITH (SYSTEM_VERSIONING = ON (HISTORY_TABLE = dbo.Candidates_History), LEDGER = ON);
GO

CREATE TABLE dbo.Voters
(
    VoterId      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Voters PRIMARY KEY,
    ErpId        VARCHAR(10)    NOT NULL CONSTRAINT UQ_Voters_ErpId UNIQUE,
    FullName     NVARCHAR(80)   NOT NULL,
    Program      NVARCHAR(40)   NOT NULL,
    CreatedAt    DATETIME2(0)   NOT NULL CONSTRAINT DF_Voters_CreatedAt DEFAULT (SYSUTCDATETIME())
);
GO

CREATE TABLE dbo.VoterTokens
(
    ElectionId   INT            NOT NULL CONSTRAINT FK_VoterTokens_Elections REFERENCES dbo.Elections (ElectionId),
    VoterId      INT            NOT NULL CONSTRAINT FK_VoterTokens_Voters    REFERENCES dbo.Voters (VoterId),
    CodeHash     BINARY(32)     NOT NULL,        -- SHA-256(pepper : code). The plain code is never stored.
    IssuedAt     DATETIME2(0)   NOT NULL CONSTRAINT DF_VoterTokens_IssuedAt DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_VoterTokens PRIMARY KEY (ElectionId, VoterId)
);
GO

CREATE TABLE dbo.Participation
(
    ElectionId   INT            NOT NULL CONSTRAINT FK_Participation_Elections REFERENCES dbo.Elections (ElectionId),
    VoterId      INT            NOT NULL CONSTRAINT FK_Participation_Voters    REFERENCES dbo.Voters (VoterId),
    VotedAt      DATETIME2(3)   NOT NULL CONSTRAINT DF_Participation_VotedAt DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT UQ_Participation_OneVotePerVoter UNIQUE (ElectionId, VoterId)
)
WITH (LEDGER = ON (APPEND_ONLY = ON));
GO

CREATE TABLE dbo.Ballots
(
    BallotId     UNIQUEIDENTIFIER NOT NULL CONSTRAINT DF_Ballots_BallotId DEFAULT (NEWID())
                                  CONSTRAINT PK_Ballots PRIMARY KEY NONCLUSTERED,
    ElectionId   INT            NOT NULL CONSTRAINT FK_Ballots_Elections REFERENCES dbo.Elections (ElectionId),
    CandidateId  INT            NOT NULL,
    ReceiptHash  BINARY(32)     NOT NULL CONSTRAINT UQ_Ballots_Receipt UNIQUE,
    CastAt       DATETIME2(3)   NOT NULL CONSTRAINT DF_Ballots_CastAt DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT FK_Ballots_Candidates FOREIGN KEY (CandidateId, ElectionId)
        REFERENCES dbo.Candidates (CandidateId, ElectionId)
)
WITH (LEDGER = ON (APPEND_ONLY = ON));
GO

CREATE CLUSTERED INDEX CIX_Ballots_Election_CastAt ON dbo.Ballots (ElectionId, CastAt);
GO

CREATE TABLE dbo.LedgerDigests
(
    DigestId     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_LedgerDigests PRIMARY KEY,
    BlockId      BIGINT         NOT NULL,
    DigestJson   NVARCHAR(4000) NOT NULL,
    CreatedAt    DATETIME2(0)   NOT NULL CONSTRAINT DF_LedgerDigests_CreatedAt DEFAULT (SYSUTCDATETIME()),
    CreatedBy    NVARCHAR(128)  NOT NULL CONSTRAINT DF_LedgerDigests_CreatedBy DEFAULT (SUSER_SNAME())
)
WITH (LEDGER = ON (APPEND_ONLY = ON));
GO
