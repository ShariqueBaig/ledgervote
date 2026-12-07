/* =====================================================================
   LedgerVote — 04_permissions.sql
   Run as the Microsoft Entra admin AFTER the Web App's system-assigned
   managed identity exists. The identity's name = the Web App name.

   The app gets the least privilege it needs:
     - EXECUTE on the stored procedures (no direct table access at all)
     - VIEW LEDGER CONTENT     (read ledger blocks/transactions, verify ledger)
     - GENERATE LEDGER DIGEST  (create integrity digests)
   ===================================================================== */

CREATE USER [ledgervote-app] FROM EXTERNAL PROVIDER;
-- If the line above fails with a directory lookup error, use the app's
-- managed identity CLIENT ID instead:
--   CREATE USER [ledgervote-app] WITH SID = <client-id as binary>, TYPE = E;

GRANT EXECUTE ON SCHEMA::dbo TO [ledgervote-app];
GRANT VIEW LEDGER CONTENT    TO [ledgervote-app];
GRANT GENERATE LEDGER DIGEST TO [ledgervote-app];

-- Belt and braces: the app can never read or change a table directly.
-- (Stored procedures still work through ownership chaining.)
DENY SELECT, INSERT, UPDATE, DELETE ON SCHEMA::dbo TO [ledgervote-app];

SELECT dp.name, dp.type_desc, dp.authentication_type_desc, p.permission_name, p.state_desc,
       ISNULL(OBJECT_NAME(p.major_id), p.class_desc) AS on_object
FROM sys.database_principals dp
JOIN sys.database_permissions p ON p.grantee_principal_id = dp.principal_id
WHERE dp.name = 'ledgervote-app'
ORDER BY p.state_desc, p.permission_name;
