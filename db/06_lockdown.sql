/* LedgerVote — 06_lockdown.sql (MASTER database). Removes every rule except app-outbound-xx.
   After this, your laptop and the portal Query editor can no longer reach the database. */
DECLARE @n SYSNAME;
DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT name FROM sys.firewall_rules WHERE name NOT LIKE 'app-outbound-%';
OPEN c; FETCH NEXT FROM c INTO @n;
WHILE @@FETCH_STATUS = 0 BEGIN EXEC sp_delete_firewall_rule @n; FETCH NEXT FROM c INTO @n; END
CLOSE c; DEALLOCATE c;
SELECT COUNT(*) AS app_rules, SUM(CASE WHEN name NOT LIKE 'app-outbound-%' THEN 1 ELSE 0 END) AS other_rules FROM sys.firewall_rules;
