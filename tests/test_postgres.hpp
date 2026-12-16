#pragma once
// premarket/postgres.hpp -- the postgres-plugin sink.
//
// The plugin table in Postgres holds prices at the feed's scale, not the program's: 100 for
// XCME and XNAS, 10000 for XCBO, and the India venues as they are. to_feed_scale() rescales
// strikeprice, ticksize and divisor and says when a value could not be rescaled exactly
// (it is then refused, never rounded); spot_fullname() gives XNAS spot rows their full name.
// Cases recorded from 7.0.0 (mappers_golden.json["feed_scale"]): every plugin row of
// test_plugin.cpp, through both.
//
// option_lots() pushes XCBO options (insttype OPTIDX or OPTSTK) with lotsize 1 and
// lotmultiple 100: the lot is one contract, and a contract is 100 shares of the underlying.
// Up to 20261214.3 they went in the other way round, lotsize 100 and lotmultiple 1, as in
// 7.0.0. The plugin file still holds those values (lotsize is the normalized lotSize, 100 for
// every XCBO row, and lotmultiple the filler 1, both pinned by test_plugin.cpp); the push
// changes them after the feed scale, and its log line counts the options it changed. Every
// other row keeps its lots: the India venues' lotsize is the exchange lot (75, 1200, ...) with
// lotmultiple 1, XNAS and XCME rows are 1 and 1, and XCBO SPOT rows are never pushed.
//
// The CREATE TABLE and the upsert (COPY into a TEMP staging table, then INSERT ... SELECT
// DISTINCT ON the primary key ... ON CONFLICT DO UPDATE) are compared with the text 7.0.0
// generated (tests/data/postgres_sql.json): the column types and the conflict target are
// what existing plugin databases were created with.
