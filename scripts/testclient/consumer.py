import argparse, json, boto3
from kafka import KafkaConsumer
try:
    from kafka.oauth.abstract import AbstractTokenProvider as _B
except Exception:
    class _B: pass

def scram(a):
    if a.username and a.password: return a.username, a.password
    sm = boto3.client("secretsmanager", region_name=a.region)
    s = json.loads(sm.get_secret_value(SecretId=a.secret_arn)["SecretString"])
    return s["username"], s["password"]

def main():
    p = argparse.ArgumentParser(description="MSK test consumer (IAM or SASL/SCRAM)")
    p.add_argument("--bootstrap", required=True, help="comma-separated bootstrap brokers")
    p.add_argument("--topic", required=True)
    p.add_argument("--auth", choices=["iam","scram"], default="iam")
    p.add_argument("--offset", choices=["earliest","latest"], default="earliest", help="auto.offset.reset when no committed offset exists")
    p.add_argument("--region", default="eu-central-1")
    p.add_argument("--secret-arn", help="Secrets Manager ARN for SCRAM creds (if not passing username/password)")
    p.add_argument("--username")
    p.add_argument("--password")
    p.add_argument("--group", default="emnify-test-group", help="use the SAME group across Regions so offset sync lets you resume without reprocessing")
    p.add_argument("--max", type=int, default=50)
    p.add_argument("--timeout", type=int, default=20000, help="consumer_timeout_ms; exits after this idle period")
    a = p.parse_args()
    kw = dict(bootstrap_servers=a.bootstrap.split(","), security_protocol="SASL_SSL", group_id=a.group,
              auto_offset_reset=a.offset, enable_auto_commit=True, consumer_timeout_ms=a.timeout)
    if a.auth == "iam":
        from aws_msk_iam_sasl_signer import MSKAuthTokenProvider
        reg = a.region
        class TP(_B):
            def token(self):
                t, _ = MSKAuthTokenProvider.generate_auth_token(reg)
                return t
        kw.update(sasl_mechanism="OAUTHBEARER", sasl_oauth_token_provider=TP())
    else:
        u, pw = scram(a)
        kw.update(sasl_mechanism="SCRAM-SHA-512", sasl_plain_username=u, sasl_plain_password=pw)
    c = KafkaConsumer(a.topic, **kw)
    n = 0
    for m in c:
        print(m.partition, m.offset, m.value.decode())
        n += 1
        if n >= a.max: break
    print("consumed", n, "messages from", a.topic)

if __name__ == "__main__":
    main()
