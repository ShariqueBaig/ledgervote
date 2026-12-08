/* =====================================================================
   LedgerVote — 05_firewall.sql   (run in the MASTER database as the Entra admin)
   Server-level firewall = ONLY the Web App's possible outbound IPv4 addresses
   (App Service > Networking > Outbound addresses). "Allow Azure services" stays OFF,
   and the temporary developer rules are removed at the end of setup.
   ===================================================================== */
EXEC sp_set_firewall_rule N'app-outbound-01', '20.255.186.2', '20.255.186.2';
EXEC sp_set_firewall_rule N'app-outbound-02', '20.6.178.250', '20.6.178.250';
EXEC sp_set_firewall_rule N'app-outbound-03', '20.247.40.166', '20.247.40.166';
EXEC sp_set_firewall_rule N'app-outbound-04', '57.158.88.126', '57.158.88.126';
EXEC sp_set_firewall_rule N'app-outbound-05', '20.255.214.77', '20.255.214.77';
EXEC sp_set_firewall_rule N'app-outbound-06', '20.255.186.189', '20.255.186.189';
EXEC sp_set_firewall_rule N'app-outbound-07', '4.192.75.156', '4.192.75.156';
EXEC sp_set_firewall_rule N'app-outbound-08', '57.158.73.47', '57.158.73.47';
EXEC sp_set_firewall_rule N'app-outbound-09', '20.239.244.233', '20.239.244.233';
EXEC sp_set_firewall_rule N'app-outbound-10', '4.192.74.9', '4.192.74.9';
EXEC sp_set_firewall_rule N'app-outbound-11', '20.247.51.208', '20.247.51.208';
EXEC sp_set_firewall_rule N'app-outbound-12', '20.24.248.50', '20.24.248.50';
EXEC sp_set_firewall_rule N'app-outbound-13', '20.6.158.160', '20.6.158.160';
EXEC sp_set_firewall_rule N'app-outbound-14', '20.239.234.78', '20.239.234.78';
EXEC sp_set_firewall_rule N'app-outbound-15', '20.6.176.250', '20.6.176.250';
EXEC sp_set_firewall_rule N'app-outbound-16', '20.239.224.213', '20.239.224.213';
EXEC sp_set_firewall_rule N'app-outbound-17', '20.239.112.129', '20.239.112.129';
EXEC sp_set_firewall_rule N'app-outbound-18', '57.158.83.38', '57.158.83.38';
EXEC sp_set_firewall_rule N'app-outbound-19', '4.144.60.19', '4.144.60.19';
EXEC sp_set_firewall_rule N'app-outbound-20', '57.158.98.29', '57.158.98.29';
EXEC sp_set_firewall_rule N'app-outbound-21', '4.144.47.145', '4.144.47.145';
EXEC sp_set_firewall_rule N'app-outbound-22', '57.158.73.204', '57.158.73.204';
EXEC sp_set_firewall_rule N'app-outbound-23', '20.6.146.193', '20.6.146.193';
EXEC sp_set_firewall_rule N'app-outbound-24', '20.255.214.61', '20.255.214.61';
EXEC sp_set_firewall_rule N'app-outbound-25', '20.247.41.243', '20.247.41.243';
EXEC sp_set_firewall_rule N'app-outbound-26', '57.158.89.57', '57.158.89.57';
EXEC sp_set_firewall_rule N'app-outbound-27', '20.247.40.128', '20.247.40.128';
EXEC sp_set_firewall_rule N'app-outbound-28', '20.239.242.116', '20.239.242.116';
EXEC sp_set_firewall_rule N'app-outbound-29', '20.239.237.193', '20.239.237.193';
EXEC sp_set_firewall_rule N'app-outbound-30', '20.187.233.165', '20.187.233.165';
EXEC sp_set_firewall_rule N'app-outbound-31', '20.187.234.102', '20.187.234.102';
EXEC sp_set_firewall_rule N'app-outbound-32', '20.6.178.126', '20.6.178.126';
EXEC sp_set_firewall_rule N'app-outbound-33', '20.187.235.70', '20.187.235.70';
EXEC sp_set_firewall_rule N'app-outbound-34', '20.255.185.214', '20.255.185.214';
EXEC sp_set_firewall_rule N'app-outbound-35', '20.255.185.220', '20.255.185.220';
EXEC sp_set_firewall_rule N'app-outbound-36', '4.192.75.95', '4.192.75.95';
EXEC sp_set_firewall_rule N'app-outbound-37', '20.255.217.76', '20.255.217.76';
EXEC sp_set_firewall_rule N'app-outbound-38', '57.158.89.244', '57.158.89.244';
EXEC sp_set_firewall_rule N'app-outbound-39', '20.239.242.229', '20.239.242.229';
EXEC sp_set_firewall_rule N'app-outbound-40', '20.6.179.77', '20.6.179.77';
EXEC sp_set_firewall_rule N'app-outbound-41', '20.255.187.90', '20.255.187.90';
EXEC sp_set_firewall_rule N'app-outbound-42', '57.158.90.8', '57.158.90.8';
EXEC sp_set_firewall_rule N'app-outbound-43', '20.189.109.97', '20.189.109.97';
GO
SELECT name, start_ip_address, end_ip_address FROM sys.firewall_rules ORDER BY name;

/* ---- End of setup: remove every temporary developer rule ---- */
DECLARE @n SYSNAME;
DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT name FROM sys.firewall_rules WHERE name NOT LIKE 'app-outbound-%';
OPEN c; FETCH NEXT FROM c INTO @n;
WHILE @@FETCH_STATUS = 0 BEGIN EXEC sp_delete_firewall_rule @n; FETCH NEXT FROM c INTO @n; END
CLOSE c; DEALLOCATE c;
SELECT COUNT(*) AS app_rules, SUM(CASE WHEN name NOT LIKE 'app-outbound-%' THEN 1 ELSE 0 END) AS other_rules FROM sys.firewall_rules;
