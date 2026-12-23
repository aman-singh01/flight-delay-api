# flight-delay-api: AWS reference architecture (Terraform, zero cost)

A small serverless API over the NYC flight-delays fact table: `GET /delay?airline=Delta&origin=JFK&hour=18` returns flights, delayed, delay rate and a 95% Wilson interval.

**Status, stated plainly:** the Lambda code is tested offline (6 tests; totals match the project's SQL results). The Terraform passes `terraform fmt` and `terraform validate`. It was applied (13 resources) and destroyed against a local **moto** server, and the Lambda was invoked there and returned the expected figures for AirTran (3,175 flights, 1,100 delayed). **It has not been deployed to real AWS**, no AWS bill has been incurred, and the API Gateway route was checked for existence only, not called over HTTP (moto does not proxy API Gateway v2 requests). LocalStack's current image requires an account token, so it was not used.

## Architecture
S3 (private, versioned) holds `delay_facts.csv` -> Lambda (Python 3.12, least-privilege IAM role: read one object, write its own logs) -> API Gateway HTTP API (`GET /delay`) -> CloudWatch Logs (14-day retention).

## Run the tests (no AWS, no Docker)
```
python -m unittest discover -s tests -v
```

## Run against moto (free, local, no account)
Needs Docker running (moto executes Lambda in a container from `public.ecr.aws/lambda/python:3.12`), Terraform and Python.
```
pip install "moto[server]"
moto_server -p 5000
terraform init
terraform apply -var aws_endpoint=http://localhost:5000
```
Invoke the function with boto3 (`endpoint_url="http://localhost:5000"`) and an event like `{"queryStringParameters": {"airline": "AirTran"}}`. Tear down with `terraform destroy -var aws_endpoint=http://localhost:5000`.

LocalStack's latest image refuses to start without an auth token, so these instructions use moto instead.

## Real AWS (optional, not required)
Only with a billing alarm in place and a plan to `terraform destroy` afterwards. Omit `aws_endpoint`.

## What this demonstrates
Infrastructure as code, least-privilege IAM, private-by-default storage, serverless API design, CI that checks formatting and validity of the Terraform on every push.

## Licence

The code is under the [MIT licence](LICENSE). The licence does not cover the flight data, which keeps its source's terms.
