from copy import deepcopy
import json
import unittest

from tiptoi_catalog.compiler import (
    build_manifest, compile_body, content_sha256, file_sources, json_bytes, normalized_sha256,
    parse_catalog, parse_csv,
)

from helpers import BOOK, CDN, EXTRA, FILES, catalog, csv_row, game, product


def probe(audio_id, size, status="ok"):
    return {"status": status, "audio_id": audio_id, "size_bytes": size}


class CompilerTest(unittest.TestCase):
    def test_metadata_text_covers_and_filename_fallback(self):
        thumb = "https://ravensburger.cloud/images/210/test.jpg"
        cover = "https://cdn.ravensburger.de/images/360/test.jpg"
        shop = "https://www.ravensburger.fr/fr-FR/pdp/123"
        url = FILES + "Mein%20Buch.gme"
        doc = parse_catalog(catalog(product(
            "00123", " Saison &amp; <i>Nature</i> ", [game("", url), game("Companion.gme", None),
                                                    game("../bad.gme", None)],
            series="<b>Série</b> &nbsp;  junior",
            description='<p>See the <b>four</b> seasons.</p><script>hidden()</script>'
                        '<style>hidden { color: red }</style><p>Listen<br>now &amp; play.</p>',
            shortDescription="<i>Short blurb</i>", categories=[" <b>Bücher</b>", "Spiele", 7, "", "Bücher"],
            ageFrom="3", ageTo=6, shopUrl=shop,
            images=[{"dimension": "360", "url": cover}, {"dimension": "210", "url": thumb},
                    {"dimension": "70", "url": "https://cdn.ravensburger.de/images/70/test.jpg"},
                    {"dimension": "999", "url": "https://evil.test/images/test.jpg"}],
        ), product("00124", "Companion", [game("Companion.gme", FILES + "Companion.gme")])))
        files = file_sources("fr_FR", doc, [])
        body = compile_body("fr_FR", doc, files, {url: probe(248, 123), FILES + "Companion.gme": probe(248, 124)})
        self.assertEqual(body["products"][0], {
            "article": "00123", "title": "Saison & Nature", "series": "Série junior",
            "description": "See the four seasons. Listen now & play.", "shortDescription": "Short blurb",
            "ageFrom": 3, "ageTo": 6, "categories": ["Bücher", "Spiele"], "thumbUrl": thumb,
            "coverUrl": cover, "shopUrl": shop,
            "files": [{"filename": "Companion.gme", "catalogFileId": "459"},
                      {"filename": "Mein Buch.gme", "catalogFileId": "459"}],
        })
        self.assertEqual(len(body["files"]), 2, "shared audio IDs keep both filenames")

    def test_cover_fallback_and_allowlisted_shop(self):
        small = "https://ravensburger.cloud/images/70/test.jpg"
        large = "https://ravensburger.cloud/images/209/test.jpg"
        doc = parse_catalog(catalog(product(shopUrl="https://evil.test/book", ageFrom=0, ageTo=-2, images=[
            {"dimension": 209, "url": large}, {"dimension": 70, "url": small},
        ])))
        body = compile_body("de_DE", doc, file_sources("de_DE", doc, []), {BOOK: probe(248, 123)})
        item = body["products"][0]
        self.assertEqual((item["thumbUrl"], item["coverUrl"]), (large, large))
        self.assertEqual(item["shopUrl"], "https://www.ravensburger.de/de-DE/pdp/49230")
        self.assertIsNone(item["ageFrom"])
        self.assertIsNone(item["ageTo"])

    def test_cover_sizes_match_kotlin_and_keep_equal_dimensions_in_publisher_order(self):
        thumb = "https://ravensburger.cloud/images/220/z.jpg"
        same_thumb_size = "https://ravensburger.cloud/images/220/a.jpg"
        first_large = "https://ravensburger.cloud/images/500/z.jpg"
        cover = "https://ravensburger.cloud/images/500/a.jpg"
        data = product(images=[
            {"dimension": 500, "url": first_large}, {"dimension": "220", "url": thumb},
            {"dimension": 999, "url": "https://evil.test/images/no.jpg"},
            {"dimension": 360, "url": "https://ravensburger.cloud/images/360/test.jpg"},
            {"dimension": 220, "url": same_thumb_size}, {"dimension": 500, "url": cover},
            {"dimension": "2147483648", "url": "https://ravensburger.cloud/images/no-size.jpg"},
        ])
        doc = parse_catalog(catalog(data))
        body = compile_body("de_DE", doc, file_sources("de_DE", doc, []), {BOOK: probe(248, 123)})
        item = body["products"][0]
        self.assertEqual((item["thumbUrl"], item["coverUrl"]), (thumb, cover))
        data["images"].reverse()
        reordered = parse_catalog(catalog(data))
        self.assertNotEqual(normalized_sha256(doc), normalized_sha256(reordered))

    def test_malformed_products_skipped_and_only_usable_url_can_validate_feed(self):
        orphan = product("19", games=[game(url=None)])
        disallowed = product("20", games=[game(url="https://evil.test/Book.gme")])
        unusable = [orphan, disallowed, product("24", games=[game("../bad.gme")])]
        with self.assertRaisesRegex(ValueError, "allowlisted GME"):
            parse_catalog(catalog(*unusable))
        valid = product(21)
        doc = parse_catalog(catalog(
            None, 42, product(True), product("bad"), product("14", name=None), product("15", name=[]),
            product("16", name=1), product("17", name=" <b> </b> "), product("18", games="bad"),
            *unusable, valid,
        ))
        self.assertEqual(doc["products"], [orphan, disallowed, valid])
        downloads = file_sources("fr_FR", doc, [])
        self.assertEqual([source.url for source in downloads], [BOOK])
        body = compile_body("fr_FR", doc, downloads, {BOOK: probe(248, 123)})
        self.assertEqual([item["article"] for item in body["products"]], ["19", "21"])

    def test_csv_enrichment_exact_host_and_support_exclusion(self):
        smart = FILES + "SMART_Kronjuwelen.gme"
        quiz = FILES + "WWW_Quiz_Insekten.gme"
        support = FILES + "WissenManage.gme"
        other_support = FILES + "ManagerAlias.gme"
        doc = parse_catalog(catalog(product(games=[
            game("smart_kronjuwelen.gme", smart), game("WWW_Quiz_Insekten.gme", quiz),
            game("WissenManage.gme", support), game("ManagerAlias.gme", other_support),
        ]), product("49231", "Support only", [game("WissenManage.gme", support)])))
        raw = (
            csv_row("SMART_Kronjuwelen", 11, 1000, CDN + "SMART_Kronjuwelen.gme")
            + csv_row("WWW_Quiz_Insekten.gme", 22, 2000, CDN + "WWW_Quiz_Insekten.gme")
            + csv_row("Abenteuer_Supermarkt", 33, 3000, CDN + "Abenteuer_Supermarkt.gme")
            + csv_row("Weltkarte", 44, 4000, CDN + "Weltkarte.gme")
            + csv_row("Puzzle_Entdecker_Bauernhof_RL", 45, 4500, CDN + "Puzzle_Entdecker_Bauernhof_RL.gme")
        )
        entries = parse_csv(raw)
        probes = {smart: probe(111, 101), quiz: probe(222, 202), support: probe(14999, 303),
                  other_support: probe(14999, 333), CDN + "Weltkarte.gme": probe(444, 404)}
        body = compile_body("de_DE", doc, file_sources("de_DE", doc, entries), probes)
        files = {file["filename"]: (file["url"], file["audioId"], file["sizeBytes"], file["support"])
                 for file in body["files"]}
        self.assertEqual(files, {
            "Abenteuer_Supermarkt.gme": (CDN + "Abenteuer_Supermarkt.gme", 33, 3000, False),
            "Weltkarte.gme": (CDN + "Weltkarte.gme", 444, 404, False),
            "Puzzle_Entdecker_Bauernhof_RL.gme": (CDN + "Puzzle_Entdecker_Bauernhof_RL.gme", 45, 4500, False),
            "smart_kronjuwelen.gme": (smart, 111, 101, False),
            "WWW_Quiz_Insekten.gme": (quiz, 222, 202, False),
            "WissenManage.gme": (support, 14999, 303, True),
            "ManagerAlias.gme": (other_support, 14999, 333, True),
        })
        self.assertEqual(len(body["products"]), 1)
        self.assertEqual([ref["filename"] for ref in body["products"][0]["files"]],
                         ["smart_kronjuwelen.gme", "WWW_Quiz_Insekten.gme"])
        missing = compile_body("de_DE", doc, file_sources("de_DE", doc, entries),
                               {EXTRA: probe(None, None, "invalid")})
        self.assertNotIn(smart, [file["url"] for file in missing["files"]])
        self.assertEqual(len(file_sources("fr_FR", doc, entries)), 4)

    def test_latin1_quoted_csv_and_invalid_row_filtering(self):
        entries = parse_csv(
            b'Items._id,Items._version,Items._url,Items._fileName,Items._fileSize\r\n'
            + b'193,2,https://cdn.ravensburger.de/Mein%20gro%C3%9Fes%20Buch.gme,"Mein gro\xdfes, Buch",100\r\n'
            + csv_row("Bad", url="https://evil.test/Bad.gme")
            + csv_row("Another", url=FILES + "Another.gme")
            + csv_row("../bad")
            + csv_row("Tiny", size=27)
        )
        self.assertEqual([(entry.filename, entry.csv_audio_id, entry.csv_size) for entry in entries],
                         [("Mein großes, Buch.gme", 193, 100)])
        with self.assertRaises(ValueError):
            parse_csv(csv_row(audio_id=0))
        entries = parse_csv(csv_row())
        doc = compile_body("de_DE", None, entries, {EXTRA: probe(None, None, "invalid")})
        self.assertEqual(doc["files"], [])

    def test_determinism_and_stability(self):
        first = parse_catalog(catalog(
            product("29"),
            product("0010", games=[game(), game("Companion.gme", FILES + "Companion.gme")],
                    images=[{"dimension": 210, "url": "https://cdn.ravensburger.de/images/210/test.jpg"},
                            {"dimension": 360, "url": "https://cdn.ravensburger.de/images/360/test.jpg"}]),
            product("10"), marketingTiles=["before"], modifiedAt="yesterday",
        ))
        second = deepcopy(first)
        second["modifiedAt"] = "today"
        second["marketingTiles"] = ["after"]
        second["products"][1]["gameFiles"].reverse()
        second["products"][1]["images"].reverse()
        second["products"].reverse()
        self.assertEqual(normalized_sha256(first), normalized_sha256(second))
        probes = {BOOK: probe(1, 24), FILES + "Companion.gme": probe(1, 24)}
        bodies = [compile_body("de_DE", doc, file_sources("de_DE", doc, []), probes) for doc in (first, second)]
        self.assertEqual(json_bytes(bodies[0]), json_bytes(bodies[1]))
        self.assertEqual([entry["article"] for entry in bodies[0]["products"]], ["0010", "10", "29"])
        self.assertEqual(content_sha256({**bodies[0], "updatedAt": "before"}),
                         content_sha256({**bodies[1], "sourceUpdatedAt": "after"}))
        second["products"][2]["description"] = "Changed"
        changed = compile_body("de_DE", second, file_sources("de_DE", second, []), probes)
        self.assertNotEqual(content_sha256(bodies[0]), content_sha256(changed))

    def test_catalog_validation_and_manifest(self):
        for raw in (b"{}", b'{"products":[]}', b'{"products":[{"id":true,"name":"n"}]}',
                    catalog(product("bad")), catalog(product(name=" ")), catalog(*([product()] * 10001))):
            with self.subTest(raw=raw[:80]), self.assertRaises(ValueError):
                parse_catalog(raw)
        info = {"last_changed_at": 100, "file_count": 1, "product_count": 1, "compiled_sha256": "test"}
        manifest = build_manifest({"it_IT": info, "nl_NL": info, "de_DE": info, "ru_RU": {**info, "file_count": 0}})
        self.assertEqual([entry["locale"] for entry in manifest["locales"]], ["de_DE", "nl_NL", "it_IT"])
        self.assertEqual(manifest["updatedAt"], "1970-01-01T00:01:40Z")
        self.assertEqual(manifest["locales"][0]["etag"], 'W/"test"')
        self.assertEqual(json.loads(json_bytes(manifest)), manifest)
