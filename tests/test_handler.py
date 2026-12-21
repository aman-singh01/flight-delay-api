"""Offline tests (no AWS, no Docker): python -m unittest discover -s tests"""
import csv
import json
import os
import sys
import unittest

HERE = os.path.dirname(__file__)
sys.path.insert(0, os.path.join(HERE, "..", "lambda"))
import handler  # noqa: E402

with open(os.path.join(HERE, "..", "lambda", "delay_facts.csv"), newline="", encoding="utf-8") as f:
    ROWS = list(csv.DictReader(f))


def call(params):
    return handler.handler({"queryStringParameters": params}, None, rows=ROWS)


class HandlerTests(unittest.TestCase):
    def test_network_totals_match_project_repo(self):
        body = json.loads(call({})["body"])
        self.assertEqual(body["flights"], 327346)
        self.assertAlmostEqual(body["delay_rate"], 0.2447, places=4)

    def test_airline_matches_sql_results(self):
        body = json.loads(call({"airline": "AirTran"})["body"])
        self.assertEqual((body["flights"], body["delayed"]), (3175, 1100))

    def test_filters_combine(self):
        everything = json.loads(call({"airline": "Delta"})["body"])["flights"]
        one_origin = json.loads(call({"airline": "Delta", "origin": "JFK"})["body"])["flights"]
        self.assertLess(one_origin, everything)

    def test_interval_brackets_rate(self):
        body = json.loads(call({"airline": "Delta"})["body"])
        self.assertLess(body["ci_low"], body["delay_rate"])
        self.assertGreater(body["ci_high"], body["delay_rate"])

    def test_bad_hour_is_400(self):
        self.assertEqual(call({"hour": "abc"})["statusCode"], 400)
        self.assertEqual(call({"hour": "40"})["statusCode"], 400)

    def test_no_match_returns_null_rate(self):
        body = json.loads(call({"airline": "Nope"})["body"])
        self.assertEqual(body["flights"], 0)
        self.assertIsNone(body["delay_rate"])


if __name__ == "__main__":
    unittest.main()
