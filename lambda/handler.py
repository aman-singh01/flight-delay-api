"""Lambda handler: delay-rate lookup over the NYC flight-delays fact table.

GET /delay?airline=Delta&origin=JFK&hour=18   (all params optional)
Returns flights, delayed, delay_rate and a 95% Wilson interval for the filtered rows.
The CSV is read from S3 (DATA_BUCKET / DATA_KEY) once per container and cached.
"""
import csv
import io
import json
import math
import os

_ROWS = None


def _load_from_s3():
    import boto3  # available in the Lambda runtime; imported lazily so tests run without it

    kwargs = {}
    if os.environ.get("AWS_ENDPOINT_URL"):
        kwargs["endpoint_url"] = os.environ["AWS_ENDPOINT_URL"]
    body = boto3.client("s3", **kwargs).get_object(
        Bucket=os.environ["DATA_BUCKET"], Key=os.environ["DATA_KEY"]
    )["Body"].read().decode("utf-8")
    return list(csv.DictReader(io.StringIO(body)))


def wilson(delayed, flights, z=1.96):
    if flights == 0:
        return (0.0, 0.0)
    p = delayed / flights
    centre = p + z * z / (2 * flights)
    margin = z * math.sqrt(p * (1 - p) / flights + z * z / (4 * flights * flights))
    denom = 1 + z * z / flights
    return ((centre - margin) / denom, (centre + margin) / denom)


def summarize(rows, airline=None, origin=None, hour=None):
    flights = delayed = 0
    for r in rows:
        if airline and r["airline"].lower() != airline.lower():
            continue
        if origin and r["origin"].upper() != origin.upper():
            continue
        if hour is not None and int(r["hour"]) != hour:
            continue
        flights += int(r["flights"])
        delayed += int(r["delayed"])
    lo, hi = wilson(delayed, flights)
    return {
        "flights": flights,
        "delayed": delayed,
        "delay_rate": round(delayed / flights, 4) if flights else None,
        "ci_low": round(lo, 4),
        "ci_high": round(hi, 4),
    }


def _response(status, body):
    return {"statusCode": status, "headers": {"content-type": "application/json"}, "body": json.dumps(body)}


def handler(event, context, rows=None):
    global _ROWS
    q = (event or {}).get("queryStringParameters") or {}
    hour = None
    if q.get("hour") not in (None, ""):
        try:
            hour = int(q["hour"])
        except ValueError:
            return _response(400, {"error": "hour must be an integer 0-23"})
        if not 0 <= hour <= 23:
            return _response(400, {"error": "hour must be an integer 0-23"})
    if rows is None:
        if _ROWS is None:
            _ROWS = _load_from_s3()
        rows = _ROWS
    return _response(200, summarize(rows, q.get("airline"), q.get("origin"), hour))
