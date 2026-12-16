#include "test_postgres.hpp"

#include <doctest/doctest.h>

#include "fixture.hpp"
#include "premarket/plugin.hpp"
#include "premarket/postgres.hpp"

using namespace premarket;

namespace {
std::map<std::string, std::string> by_column(const plugin::PluginRow& out) {
    std::map<std::string, std::string> row;
    for (std::size_t i = 0; i < out.size(); ++i) row[plugin::PLUGIN_COLUMNS[i]] = out[i];
    return row;
}
}  // namespace

TEST_CASE("feed scale and spot names agree with 7.0.0") {
    for (const auto& c : fixture::golden("feed_scale")) {
        auto in = fixture::strings(c["in"]);
        CAPTURE(in["exch"]);
        CAPTURE(in["name"]);
        auto scaled = postgres::to_feed_scale(in);
        postgres::spot_fullname(scaled.row);
        CHECK(scaled.row == fixture::strings(c["out"]));
        CHECK(scaled.inexact == c["inexact"].get<bool>());
    }
}

TEST_CASE("XCBO options are pushed with lotsize 1 and lotmultiple 100") {
    plugin::Normalized spxw = {
        {"script", "SPXW  261218C07000000"}, {"scriptToken", "20439"},          {"counterTokenV2", "20439"},
        {"scriptInstrumentType", "OPTIDX"}, {"scriptInstrumentType2", "OPTION"}, {"optionType", "CALL"},
        {"strike", "7000000000000"},         {"underlying", "SPXW"},             {"underlying_root", "SPXW"},
        {"multiplier", "1000000000"},        {"lotSize", "100"},
    };
    auto file_row = by_column(plugin::map_row(spxw, "2026-12-16", "XCBO"));
    CHECK(file_row["lotsize"] == "100");
    CHECK(file_row["lotmultiple"] == "1");

    auto scaled = postgres::to_feed_scale(file_row);
    CHECK_FALSE(postgres::spot_fullname(scaled.row));
    CHECK(postgres::option_lots(scaled.row));
    CHECK(scaled.row["lotsize"] == "1");
    CHECK(scaled.row["lotmultiple"] == "100");
    CHECK(scaled.row["divisor"] == "10000");
    CHECK(scaled.row["strikeprice"] == "70000000");
    CHECK(scaled.row["optiontype"] == "CE");

    auto again = scaled.row;
    CHECK_FALSE(postgres::option_lots(again));
    CHECK(again == scaled.row);

    auto spy = file_row;
    spy["insttype"] = "OPTSTK";
    spy["symbol"] = "SPY";
    CHECK(postgres::option_lots(spy));
    CHECK(spy["lotsize"] == "1");
    CHECK(spy["lotmultiple"] == "100");
}

TEST_CASE("every other row keeps its lots") {
    const std::vector<std::map<std::string, std::string>> rows = {
        {{"exch", "XCBO"}, {"insttype", "SPOT"}, {"lotsize", "100"}, {"lotmultiple", "1"}},
        {{"exch", "XNAS"}, {"insttype", "EQUITY"}, {"lotsize", "1"}, {"lotmultiple", "1"}},
        {{"exch", "XCME"}, {"insttype", "OPTIDX"}, {"lotsize", "1"}, {"lotmultiple", "1"}},
        {{"exch", "XNSE"}, {"insttype", "OPTIDX"}, {"lotsize", "75"}, {"lotmultiple", "1"}},
        {{"exch", "XNSE"}, {"insttype", "OPTSTK"}, {"lotsize", "1200"}, {"lotmultiple", "1"}},
        {{"exch", "XBOM"}, {"insttype", "OPTIDX"}, {"lotsize", "20"}, {"lotmultiple", "1"}},
        {{"exch", "XIMC"}, {"insttype", "OPTFUT"}, {"lotsize", "100"}, {"lotmultiple", "1"}},
    };
    for (auto row : rows) {
        CAPTURE(row["exch"]);
        CAPTURE(row["insttype"]);
        auto before = row;
        CHECK_FALSE(postgres::option_lots(row));
        CHECK(row == before);
    }
}

TEST_CASE("the generated SQL is 7.0.0's, word for word") {
    auto expected = jsonio::read(fixture::test_data("postgres_sql.json"));
    CHECK(postgres::create_table_sql("public", "contracts") == expected["create"].get<std::string>());
    CHECK(postgres::upsert_sql("public", "contracts") == expected["upsert"].get<std::string>());
}
