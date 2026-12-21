terraform {
  required_version = ">= 1.5"
  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 5.0" }
    archive = { source = "hashicorp/archive", version = "~> 2.4" }
  }
}

variable "aws_endpoint" {
  description = "Set to http://localhost:4566 to target LocalStack. Leave null for real AWS."
  type        = string
  default     = null
}

variable "name" {
  type    = string
  default = "flight-delay-api"
}

provider "aws" {
  region                      = "us-east-1"
  access_key                  = var.aws_endpoint == null ? null : "test"
  secret_key                  = var.aws_endpoint == null ? null : "test"
  skip_credentials_validation = var.aws_endpoint != null
  skip_metadata_api_check     = var.aws_endpoint != null
  skip_requesting_account_id  = var.aws_endpoint != null
  s3_use_path_style           = var.aws_endpoint != null

  endpoints {
    s3           = var.aws_endpoint
    lambda       = var.aws_endpoint
    iam          = var.aws_endpoint
    apigatewayv2 = var.aws_endpoint
    cloudwatch   = var.aws_endpoint
    logs         = var.aws_endpoint
    sts          = var.aws_endpoint
  }
}

# ---- data bucket: private, versioned, holds the fact table
resource "aws_s3_bucket" "data" {
  bucket = "${var.name}-data"
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket                  = aws_s3_bucket.data.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "data" {
  bucket = aws_s3_bucket.data.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_object" "facts" {
  bucket = aws_s3_bucket.data.id
  key    = "delay_facts.csv"
  source = "${path.module}/lambda/delay_facts.csv"
  etag   = filemd5("${path.module}/lambda/delay_facts.csv")
}

# ---- least-privilege role: read one object, write its own logs
data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  name               = "${var.name}-role"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

data "aws_iam_policy_document" "perms" {
  statement {
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.data.arn}/${aws_s3_object.facts.key}"]
  }
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.lambda.arn}:*"]
  }
}

resource "aws_iam_role_policy" "lambda" {
  name   = "${var.name}-policy"
  role   = aws_iam_role.lambda.id
  policy = data.aws_iam_policy_document.perms.json
}

# ---- function
resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${var.name}"
  retention_in_days = 14
}

data "archive_file" "lambda" {
  type        = "zip"
  source_dir  = "${path.module}/lambda"
  output_path = "${path.module}/build/lambda.zip"
  excludes    = ["delay_facts.csv", "__pycache__"]
}

resource "aws_lambda_function" "api" {
  function_name    = var.name
  role             = aws_iam_role.lambda.arn
  runtime          = "python3.12"
  handler          = "handler.handler"
  filename         = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  timeout          = 10
  memory_size      = 256

  environment {
    variables = {
      DATA_BUCKET = aws_s3_bucket.data.id
      DATA_KEY    = aws_s3_object.facts.key
    }
  }
  depends_on = [aws_cloudwatch_log_group.lambda]
}

# ---- HTTP API in front of it
resource "aws_apigatewayv2_api" "http" {
  name          = var.name
  protocol_type = "HTTP"
}

resource "aws_apigatewayv2_integration" "lambda" {
  api_id                 = aws_apigatewayv2_api.http.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.api.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "delay" {
  api_id    = aws_apigatewayv2_api.http.id
  route_key = "GET /delay"
  target    = "integrations/${aws_apigatewayv2_integration.lambda.id}"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.http.id
  name        = "$default"
  auto_deploy = true
}

resource "aws_lambda_permission" "apigw" {
  statement_id  = "AllowInvokeFromApi"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.http.execution_arn}/*/*"
}

output "api_id" {
  value = aws_apigatewayv2_api.http.id
}

output "invoke_url_hint" {
  value = var.aws_endpoint == null ? aws_apigatewayv2_api.http.api_endpoint : "${var.aws_endpoint}/restapis/${aws_apigatewayv2_api.http.id}/ (check LocalStack docs for the v2 URL form)"
}
