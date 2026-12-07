/* =====================================================================
   LedgerVote — 03_seed.sql   (demo data: fictional IBA-style elections)
   320 fictional voters, one finished election with a full ballot history
   (for the replay slider), one live election, and one draft.
   ===================================================================== */
SET NOCOUNT ON;

DECLARE @First TABLE (i INT IDENTITY(0,1), n NVARCHAR(30));
INSERT @First (n) VALUES
 (N'Ayesha'),(N'Hamza'),(N'Fatima'),(N'Ali'),(N'Zara'),(N'Bilal'),(N'Hira'),(N'Usman'),(N'Mahnoor'),(N'Saad'),
 (N'Iqra'),(N'Ahmed'),(N'Sana'),(N'Taha'),(N'Maryam'),(N'Hassan'),(N'Alishba'),(N'Faraz'),(N'Rida'),(N'Danish'),
 (N'Areeba'),(N'Shayan'),(N'Noor'),(N'Owais'),(N'Laiba'),(N'Zain'),(N'Anaya'),(N'Rayyan'),(N'Eman'),(N'Fahad'),
 (N'Kinza'),(N'Haris'),(N'Mehwish'),(N'Arsalan'),(N'Sidra'),(N'Talha'),(N'Amna'),(N'Junaid'),(N'Hafsa'),(N'Murtaza');
DECLARE @Last TABLE (i INT IDENTITY(0,1), n NVARCHAR(30));
INSERT @Last (n) VALUES
 (N'Khan'),(N'Siddiqui'),(N'Qureshi'),(N'Shaikh'),(N'Ahmed'),(N'Baloch'),(N'Memon'),(N'Rizvi'),(N'Hussain'),(N'Malik'),
 (N'Javed'),(N'Mirza'),(N'Farooq'),(N'Abbasi'),(N'Hashmi'),(N'Ansari'),(N'Chaudhry'),(N'Zaidi'),(N'Butt'),(N'Naqvi');
DECLARE @Prog TABLE (i INT IDENTITY(0,1), n NVARCHAR(40));
INSERT @Prog (n) VALUES
 (N'BBA'),(N'BS Computer Science'),(N'BS Economics'),(N'BS Accounting & Finance'),
 (N'BS Social Sciences'),(N'BS Mathematics'),(N'MBA');

;WITH nums AS (SELECT TOP (320) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS k FROM sys.all_objects)
INSERT dbo.Voters (ErpId, FullName, Program)
SELECT CONCAT('27', RIGHT(CONCAT('000', k + 1), 3)),
       f.n + N' ' + l.n,
       p.n
FROM nums
JOIN @First f ON f.i = k % 40
JOIN @Last  l ON l.i = (k * 7 + k / 40) % 20
JOIN @Prog  p ON p.i = (k * 3) % 7;

/* ---------- Elections ---------- */
DECLARE @e1 INT, @e2 INT, @e3 INT, @now DATETIME2(0) = SYSUTCDATETIME();

INSERT dbo.Elections (Title, Description, OpensAt, ClosesAt, Status)
VALUES (N'Student Council 2026 — President',
        N'Campus-wide vote for the President of the Student Council. Polling ran for 33 hours across all programs.',
        '2026-11-23T04:00:00', '2026-11-24T13:00:00', 'Closed');
SET @e1 = SCOPE_IDENTITY();

INSERT dbo.Elections (Title, Description, OpensAt, ClosesAt, Status)
VALUES (N'Computer Society 2026–27 — President',
        N'Elect the next President of the Computer Society. Every registered student received a one-time voting code.',
        DATEADD(HOUR, -22, @now), '2026-12-31T18:00:00', 'Open');
SET @e2 = SCOPE_IDENTITY();

INSERT dbo.Elections (Title, Description, OpensAt, ClosesAt, Status)
VALUES (N'Business Society — General Secretary',
        N'Nominations are being finalised. Voting opens in January.',
        '2027-01-12T04:00:00', '2027-01-13T12:00:00', 'Draft');
SET @e3 = SCOPE_IDENTITY();

INSERT dbo.Candidates (ElectionId, FullName, Program, Slogan, Manifesto) VALUES
 (@e1, N'Zainab Qureshi',  N'BBA',                     N'A campus that listens',
       N'Monthly open forums, a student grievance tracker with public status, and a council budget published every term.'),
 (@e1, N'Arham Siddiqui',  N'BS Computer Science',     N'Wi-Fi in every corner, results on time',
       N'Push for campus-wide Wi-Fi coverage, faster result publication, and a single app for every student service.'),
 (@e1, N'Mahnoor Baloch',  N'BS Economics',            N'Open books, open doors',
       N'Every council rupee published online, recorded council meetings, and a student seat on the canteen committee.'),
 (@e1, N'Daniyal Shaikh',  N'BS Accounting & Finance', N'More events, fewer fees',
       N'Sponsor-funded events, lower society registration fees, and an inter-university sports week.'),
 (@e2, N'Hiba Rizvi',      N'BS Computer Science',     N'A hackathon every month',
       N'Monthly hackathons with industry judges, a GPU lab booking system, and weekend bootcamps.'),
 (@e2, N'Saad Mirza',      N'BS Computer Science',     N'A mentor for every junior',
       N'Pair every first-year with a senior and an alumni mentor; quarterly career nights with tech companies.'),
 (@e2, N'Emaan Farooq',    N'BS Mathematics',          N'Open source first',
       N'A society GitHub organisation, contribution sprints, and credits for students who ship open-source work.'),
 (@e3, N'Fatima Noor',     N'BBA',                     N'Organised, on time, on budget',  NULL),
 (@e3, N'Usman Tariq',     N'BS Economics',            N'Every member counts',            NULL);

/* Every voter is eligible for elections 1 and 2. These seed codes are random and unknown
   (the admin page issues real codes); only their hashes are stored. */
INSERT dbo.VoterTokens (ElectionId, VoterId, CodeHash)
SELECT e.ElectionId, v.VoterId, HASHBYTES('SHA2_256', CONCAT('seed-unusable-', NEWID()))
FROM dbo.Voters v CROSS JOIN (VALUES (@e1), (@e2)) e(ElectionId);

/* ---------- Election 1: full history, with a lead change for the replay ---------- */
DECLARE @c1 INT = (SELECT MIN(CandidateId) FROM dbo.Candidates WHERE ElectionId = @e1);

SELECT TOP (276) VoterId, ROW_NUMBER() OVER (ORDER BY NEWID()) AS n
INTO #e1
FROM dbo.Voters ORDER BY NEWID();

ALTER TABLE #e1 ADD CastAt DATETIME2(3), CandidateId INT;

UPDATE #e1
SET CastAt = DATEADD(MILLISECOND, ABS(CHECKSUM(NEWID())) % 300000,
                 DATEADD(SECOND, n * 425, CAST('2026-11-23T04:00:00' AS DATETIME2(3)))),
    CandidateId = @c1 + x.pick
FROM #e1
CROSS APPLY (SELECT ABS(CHECKSUM(NEWID())) % 100 AS r, n / 276.0 AS phase) z
CROSS APPLY (SELECT CASE
        WHEN z.phase < 0.35 THEN CASE WHEN z.r < 40 THEN 0 WHEN z.r < 65 THEN 1 WHEN z.r < 85 THEN 2 ELSE 3 END
        WHEN z.phase < 0.70 THEN CASE WHEN z.r < 25 THEN 0 WHEN z.r < 55 THEN 1 WHEN z.r < 90 THEN 2 ELSE 3 END
        ELSE                     CASE WHEN z.r < 20 THEN 0 WHEN z.r < 42 THEN 1 WHEN z.r < 90 THEN 2 ELSE 3 END
    END AS pick) x;

INSERT dbo.Participation (ElectionId, VoterId, VotedAt)
SELECT @e1, VoterId, CastAt FROM #e1;

INSERT dbo.Ballots (ElectionId, CandidateId, ReceiptHash, CastAt)
SELECT @e1, CandidateId, HASHBYTES('SHA2_256', CONCAT('seed-receipt-', NEWID())), CastAt
FROM #e1 ORDER BY NEWID();          -- shuffled insert order: ballot rows don't line up with participation rows

/* ---------- Election 2: live, 46 ballots so far ---------- */
DECLARE @c2 INT = (SELECT MIN(CandidateId) FROM dbo.Candidates WHERE ElectionId = @e2);
DECLARE @open2 DATETIME2(3) = (SELECT OpensAt FROM dbo.Elections WHERE ElectionId = @e2);

SELECT TOP (46) VoterId, ROW_NUMBER() OVER (ORDER BY NEWID()) AS n
INTO #e2
FROM dbo.Voters ORDER BY NEWID();

ALTER TABLE #e2 ADD CastAt DATETIME2(3), CandidateId INT;

UPDATE #e2
SET CastAt = DATEADD(MILLISECOND, ABS(CHECKSUM(NEWID())) % 600000, DATEADD(SECOND, n * 1500, @open2)),
    CandidateId = @c2 + CASE WHEN ABS(CHECKSUM(NEWID())) % 100 < 38 THEN 0
                             WHEN ABS(CHECKSUM(NEWID())) % 100 < 60 THEN 1 ELSE 2 END
FROM #e2;

INSERT dbo.Participation (ElectionId, VoterId, VotedAt)
SELECT @e2, VoterId, CastAt FROM #e2;

INSERT dbo.Ballots (ElectionId, CandidateId, ReceiptHash, CastAt)
SELECT @e2, CandidateId, HASHBYTES('SHA2_256', CONCAT('seed-receipt-', NEWID())), CastAt
FROM #e2 ORDER BY NEWID();

DROP TABLE #e1;
DROP TABLE #e2;

SELECT (SELECT COUNT(*) FROM dbo.Voters) AS Voters, (SELECT COUNT(*) FROM dbo.Elections) AS Elections,
       (SELECT COUNT(*) FROM dbo.Candidates) AS Candidates, (SELECT COUNT(*) FROM dbo.Ballots) AS Ballots;
