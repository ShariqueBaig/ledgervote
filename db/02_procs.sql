/* =====================================================================
   LedgerVote — 02_procs.sql  (views + stored procedures)
   The web app's identity only gets EXECUTE on these procs and SELECT on
   the views (see 04_permissions.sql). It never touches tables directly.
   ===================================================================== */

CREATE OR ALTER VIEW dbo.vw_Results
AS
SELECT  c.ElectionId, c.CandidateId, c.FullName, c.Program, c.Slogan,
        COUNT(b.BallotId) AS Votes
FROM    dbo.Candidates c
LEFT JOIN dbo.Ballots b
       ON b.CandidateId = c.CandidateId AND b.ElectionId = c.ElectionId
GROUP BY c.ElectionId, c.CandidateId, c.FullName, c.Program, c.Slogan;
GO

CREATE OR ALTER VIEW dbo.vw_Turnout
AS
SELECT  e.ElectionId, e.Title, e.Status, e.OpensAt, e.ClosesAt,
        (SELECT COUNT(*) FROM dbo.VoterTokens   t WHERE t.ElectionId = e.ElectionId) AS Eligible,
        (SELECT COUNT(*) FROM dbo.Participation p WHERE p.ElectionId = e.ElectionId) AS Voted,
        (SELECT COUNT(*) FROM dbo.Candidates    c WHERE c.ElectionId = e.ElectionId) AS CandidateCount
FROM    dbo.Elections e;
GO

/* ---------- Public: elections ---------- */

CREATE OR ALTER PROCEDURE dbo.usp_ListElections
AS
BEGIN
    SET NOCOUNT ON;
    SELECT ElectionId, Title, Status, OpensAt, ClosesAt, Eligible, Voted, CandidateCount,
           (SELECT Description FROM dbo.Elections e WHERE e.ElectionId = t.ElectionId) AS Description
    FROM dbo.vw_Turnout t
    ORDER BY CASE WHEN Status = 'Open' THEN 0 WHEN Status = 'Draft' THEN 2 ELSE 1 END, OpensAt DESC;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_GetElection
    @ElectionId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT e.ElectionId, e.Title, e.Description, e.Status, e.OpensAt, e.ClosesAt, e.CreatedAt,
           t.Eligible, t.Voted
    FROM dbo.Elections e JOIN dbo.vw_Turnout t ON t.ElectionId = e.ElectionId
    WHERE e.ElectionId = @ElectionId;

    SELECT CandidateId, FullName, Program, Slogan, Manifesto
    FROM dbo.Candidates WHERE ElectionId = @ElectionId ORDER BY CandidateId;
END
GO

/* ---------- Public: voting (one transaction, all rules enforced in the database) ---------- */

CREATE OR ALTER PROCEDURE dbo.usp_CastVote
    @ElectionId  INT,
    @ErpId       VARCHAR(10),
    @CodeHash    BINARY(32),
    @CandidateId INT,
    @ReceiptHash BINARY(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @now DATETIME2(3) = SYSUTCDATETIME(), @VoterId INT;
    DECLARE @out TABLE (BallotId UNIQUEIDENTIFIER, CastAt DATETIME2(3));

    BEGIN TRANSACTION;

        IF NOT EXISTS (SELECT 1 FROM dbo.Elections
                       WHERE ElectionId = @ElectionId AND Status = 'Open'
                         AND @now >= OpensAt AND @now < ClosesAt)
            THROW 50001, 'This election is not open for voting right now.', 1;

        SELECT @VoterId = v.VoterId
        FROM dbo.Voters v
        JOIN dbo.VoterTokens t ON t.VoterId = v.VoterId AND t.ElectionId = @ElectionId
        WHERE v.ErpId = @ErpId AND t.CodeHash = @CodeHash;

        IF @VoterId IS NULL
            THROW 50002, 'ERP ID or voting code is incorrect.', 1;

        IF EXISTS (SELECT 1 FROM dbo.Participation WITH (UPDLOCK, HOLDLOCK)
                   WHERE ElectionId = @ElectionId AND VoterId = @VoterId)
            THROW 50003, 'A ballot has already been cast for this voter in this election.', 1;

        IF NOT EXISTS (SELECT 1 FROM dbo.Candidates WHERE CandidateId = @CandidateId AND ElectionId = @ElectionId)
            THROW 50004, 'That candidate is not standing in this election.', 1;

        -- who voted (no choice recorded)
        INSERT dbo.Participation (ElectionId, VoterId, VotedAt) VALUES (@ElectionId, @VoterId, @now);

        -- what was voted (no voter recorded)
        INSERT dbo.Ballots (ElectionId, CandidateId, ReceiptHash, CastAt)
        OUTPUT inserted.BallotId, inserted.CastAt INTO @out
        VALUES (@ElectionId, @CandidateId, @ReceiptHash, @now);

    COMMIT TRANSACTION;

    SELECT BallotId, CastAt FROM @out;
END
GO

/* ---------- Public: results, replay, receipts ---------- */

CREATE OR ALTER PROCEDURE dbo.usp_ResultsAt
    @ElectionId INT,
    @At DATETIME2(3) = NULL          -- NULL = now; otherwise "time travel" to that moment
AS
BEGIN
    SET NOCOUNT ON;
    SELECT c.CandidateId, c.FullName, c.Program, c.Slogan, COUNT(b.BallotId) AS Votes
    FROM dbo.Candidates c
    LEFT JOIN dbo.Ballots b
           ON b.CandidateId = c.CandidateId AND b.ElectionId = c.ElectionId
          AND (@At IS NULL OR b.CastAt <= @At)
    WHERE c.ElectionId = @ElectionId
    GROUP BY c.CandidateId, c.FullName, c.Program, c.Slogan
    ORDER BY Votes DESC, c.CandidateId;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_Timeline
    @ElectionId INT
AS
BEGIN
    SET NOCOUNT ON;
    -- every ballot's time + choice, nothing about the voter: powers the replay slider
    SELECT CastAt, CandidateId FROM dbo.Ballots WHERE ElectionId = @ElectionId ORDER BY CastAt;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_VerifyReceipt
    @ReceiptHash BINARY(32)
AS
BEGIN
    SET NOCOUNT ON;
    -- deliberately does NOT reveal the candidate: a receipt that proves your choice enables vote buying
    SELECT  b.BallotId, b.ElectionId, e.Title, b.CastAt,
            b.ledger_start_transaction_id  AS TransactionId,
            b.ledger_start_sequence_number AS SequenceNumber,
            tx.block_id                    AS BlockId,
            tx.transaction_ordinal         AS TransactionOrdinal,
            tx.commit_time                 AS CommitTime,
            tx.principal_name              AS PrincipalName,
            CONVERT(VARCHAR(64), tx.table_hashes, 2)          AS TableHashes,
            CONVERT(VARCHAR(64), blk.transactions_root_hash, 2) AS BlockRootHash,
            CONVERT(VARCHAR(64), blk.previous_block_hash, 2)  AS PreviousBlockHash
    FROM dbo.Ballots b
    JOIN dbo.Elections e ON e.ElectionId = b.ElectionId
    LEFT JOIN sys.database_ledger_transactions tx ON tx.transaction_id = b.ledger_start_transaction_id
    LEFT JOIN sys.database_ledger_blocks blk      ON blk.block_id = tx.block_id
    WHERE b.ReceiptHash = @ReceiptHash;
END
GO

/* ---------- Audit: ledger internals ---------- */

CREATE OR ALTER PROCEDURE dbo.usp_LedgerBlocks
    @Top INT = 8
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (@Top)
           blk.block_id AS BlockId, blk.block_size AS BlockSize,
           CONVERT(VARCHAR(64), blk.transactions_root_hash, 2) AS RootHash,
           CONVERT(VARCHAR(64), blk.previous_block_hash, 2)    AS PreviousHash,
           (SELECT MAX(commit_time) FROM sys.database_ledger_transactions t WHERE t.block_id = blk.block_id) AS ClosedAt
    FROM sys.database_ledger_blocks blk
    ORDER BY blk.block_id DESC;

    SELECT (SELECT COUNT(*) FROM sys.database_ledger_transactions) AS Transactions,
           (SELECT COUNT(*) FROM sys.database_ledger_blocks)       AS Blocks,
           (SELECT COUNT(*) FROM dbo.Ballots)                      AS Ballots,
           (SELECT COUNT(*) FROM dbo.LedgerDigests)                AS Digests;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_CandidateHistory
    @Top INT = 30
AS
BEGIN
    SET NOCOUNT ON;
    -- the updatable-ledger view keeps every INSERT / DELETE (an UPDATE = DELETE old + INSERT new)
    SELECT TOP (@Top)
           l.CandidateId, l.ElectionId, l.FullName, l.Slogan,
           l.ledger_operation_type_desc AS Operation,
           l.ledger_transaction_id      AS TransactionId,
           tx.commit_time               AS CommitTime,
           tx.principal_name            AS PrincipalName
    FROM dbo.Candidates_Ledger l
    LEFT JOIN sys.database_ledger_transactions tx ON tx.transaction_id = l.ledger_transaction_id
    ORDER BY l.ledger_transaction_id DESC, l.ledger_sequence_number DESC;
END
GO

/* Generate a database digest (hash of the latest closed block) and keep it.
   Runs as owner so the app needs no extra ledger permission; records the real caller. */
CREATE OR ALTER PROCEDURE dbo.usp_GenerateDigest
WITH EXECUTE AS OWNER
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @d TABLE (latest_digest NVARCHAR(MAX));
    INSERT @d EXEC sys.sp_generate_database_ledger_digest;
    DECLARE @json NVARCHAR(4000) = (SELECT TOP (1) latest_digest FROM @d);
    IF @json IS NOT NULL
        INSERT dbo.LedgerDigests (BlockId, DigestJson, CreatedBy)
        VALUES (CAST(JSON_VALUE(@json, '$.block_id') AS BIGINT), @json, ORIGINAL_LOGIN());
    SELECT @json AS DigestJson;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_ListDigests
    @Top INT = 10
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (@Top) DigestId, BlockId, DigestJson, CreatedAt, CreatedBy
    FROM dbo.LedgerDigests ORDER BY DigestId DESC;
END
GO

/* Runs as the database OWNER (dbo) to prove that even the most privileged
   user cannot change or delete a ballot. Dynamic SQL so the ledger error is
   raised at run time and caught here instead of failing the whole batch. */
CREATE OR ALTER PROCEDURE dbo.usp_TamperAttempt
    @ElectionId INT,
    @Kind VARCHAR(10) = 'update'
WITH EXECUTE AS OWNER
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @stmt NVARCHAR(400) =
        CASE WHEN @Kind = 'delete'
             THEN N'DELETE TOP (1) FROM dbo.Ballots WHERE ElectionId = @e;'
             ELSE N'UPDATE TOP (1) dbo.Ballots
                      SET CandidateId = (SELECT MIN(CandidateId) FROM dbo.Candidates WHERE ElectionId = @e)
                    WHERE ElectionId = @e;'
        END;
    BEGIN TRY
        EXEC sys.sp_executesql @stmt, N'@e INT', @e = @ElectionId;
        SELECT CAST(1 AS BIT) AS Succeeded, 0 AS ErrorNumber,
               N'The change went through. (This should never happen.)' AS Message,
               USER_NAME() AS RanAsUser, @stmt AS AttemptedSql;
    END TRY
    BEGIN CATCH
        SELECT CAST(0 AS BIT) AS Succeeded, ERROR_NUMBER() AS ErrorNumber,
               ERROR_MESSAGE() AS Message, USER_NAME() AS RanAsUser, @stmt AS AttemptedSql;
    END CATCH
END
GO

/* ---------- Proof-it's-Azure page ---------- */

CREATE OR ALTER PROCEDURE dbo.usp_SystemInfo
AS
BEGIN
    SET NOCOUNT ON;
    SELECT  @@SERVERNAME                                        AS ServerName,
            DB_NAME()                                           AS DatabaseName,
            CAST(SERVERPROPERTY('Edition') AS NVARCHAR(60))     AS Edition,
            CAST(DATABASEPROPERTYEX(DB_NAME(), 'ServiceObjective') AS NVARCHAR(60)) AS ServiceObjective,
            CAST(SERVERPROPERTY('ProductVersion') AS NVARCHAR(40)) AS ProductVersion,
            ORIGINAL_LOGIN()                                    AS LoginName,
            USER_NAME()                                         AS DatabaseUser,
            CAST(CONNECTIONPROPERTY('client_net_address') AS NVARCHAR(48)) AS ClientAddress,
            CAST(CONNECTIONPROPERTY('auth_scheme') AS NVARCHAR(40))        AS AuthScheme,
            CAST(CONNECTIONPROPERTY('protocol_type') AS NVARCHAR(40))      AS ProtocolType,
            SYSUTCDATETIME()                                    AS ServerTimeUtc,
            (SELECT COUNT(*) FROM sys.tables WHERE ledger_type_desc IN ('UPDATABLE_LEDGER_TABLE', 'APPEND_ONLY_LEDGER_TABLE') AND is_dropped_ledger_table = 0) AS LedgerTables;
END
GO

/* ---------- Admin ---------- */

CREATE OR ALTER PROCEDURE dbo.usp_CreateElection
    @Title NVARCHAR(120), @Description NVARCHAR(600), @OpensAt DATETIME2(0), @ClosesAt DATETIME2(0)
AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.Elections (Title, Description, OpensAt, ClosesAt, Status)
    VALUES (@Title, @Description, @OpensAt, @ClosesAt, 'Draft');
    SELECT CAST(SCOPE_IDENTITY() AS INT) AS ElectionId;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_SetElectionStatus
    @ElectionId INT, @Status VARCHAR(10)
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.Elections SET Status = @Status WHERE ElectionId = @ElectionId;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_AddCandidate
    @ElectionId INT, @FullName NVARCHAR(80), @Program NVARCHAR(40), @Slogan NVARCHAR(120), @Manifesto NVARCHAR(800)
AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.Candidates (ElectionId, FullName, Program, Slogan, Manifesto)
    VALUES (@ElectionId, @FullName, @Program, @Slogan, @Manifesto);
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_UpdateCandidate
    @CandidateId INT, @FullName NVARCHAR(80), @Program NVARCHAR(40), @Slogan NVARCHAR(120), @Manifesto NVARCHAR(800)
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.Candidates
       SET FullName = @FullName, Program = @Program, Slogan = @Slogan, Manifesto = @Manifesto
     WHERE CandidateId = @CandidateId;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_UpsertVoter
    @ErpId VARCHAR(10), @FullName NVARCHAR(80), @Program NVARCHAR(40)
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM dbo.Voters WHERE ErpId = @ErpId)
        UPDATE dbo.Voters SET FullName = @FullName, Program = @Program WHERE ErpId = @ErpId;
    ELSE
        INSERT dbo.Voters (ErpId, FullName, Program) VALUES (@ErpId, @FullName, @Program);
    SELECT VoterId FROM dbo.Voters WHERE ErpId = @ErpId;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_ListVoters
    @ElectionId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT v.VoterId, v.ErpId, v.FullName, v.Program,
           CASE WHEN t.VoterId IS NULL THEN 0 ELSE 1 END AS HasCode,
           CASE WHEN p.VoterId IS NULL THEN 0 ELSE 1 END AS HasVoted
    FROM dbo.Voters v
    LEFT JOIN dbo.VoterTokens   t ON t.VoterId = v.VoterId AND t.ElectionId = @ElectionId
    LEFT JOIN dbo.Participation p ON p.VoterId = v.VoterId AND p.ElectionId = @ElectionId
    ORDER BY v.ErpId;
END
GO

CREATE OR ALTER PROCEDURE dbo.usp_IssueToken
    @ElectionId INT, @VoterId INT, @CodeHash BINARY(32)
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM dbo.Participation WHERE ElectionId = @ElectionId AND VoterId = @VoterId)
        THROW 50010, 'This voter has already voted; a new code cannot be issued.', 1;

    IF EXISTS (SELECT 1 FROM dbo.VoterTokens WHERE ElectionId = @ElectionId AND VoterId = @VoterId)
        UPDATE dbo.VoterTokens SET CodeHash = @CodeHash, IssuedAt = SYSUTCDATETIME()
        WHERE ElectionId = @ElectionId AND VoterId = @VoterId;
    ELSE
        INSERT dbo.VoterTokens (ElectionId, VoterId, CodeHash) VALUES (@ElectionId, @VoterId, @CodeHash);
END
GO
