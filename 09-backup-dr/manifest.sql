-- manifest.sql - one line per user table: schema.table|row count|MD5 of all rows in a fixed order.
-- Run inside the backup's own transaction, and again after a restore: the two outputs must match exactly.
-- query_to_xml runs a query built per table, so no stored function is needed on the server.
SELECT format('%I.%I', schemaname, relname) AS table_name,
       (xpath('/row/n/text()', query_to_xml(format('SELECT count(*) AS n FROM %I.%I', schemaname, relname),
                                            false, true, '')))[1]::text AS row_count,
       coalesce((xpath('/row/h/text()', query_to_xml(
           format('SELECT md5(string_agg(t::text, E''\n'' ORDER BY t::text)) AS h FROM %I.%I t', schemaname, relname),
           false, true, '')))[1]::text, '-') AS content_md5
FROM pg_stat_user_tables
ORDER BY 1;
