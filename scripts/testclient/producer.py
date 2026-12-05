import argparse, time, json, boto3
from kafka import KafkaProducer
try:
    from kafka.oauth.abstract import AbstractTokenProvider as _B
except Exception:
    class _B: pass

def scram(a):
    if a.username and a.password: return a.username, a.password
    sm = boto3.client("secretsmanager", region_name=a.region)
    s = json.loads(sm.get_secret_value(SecretId=a.secret_arn)["SecretString"])
    return s["username"], s["password"]

def make(a):
    kw = dict(bootstrap_servers=a.bootstrap.split(","), security_protocol="SASL_SSL", retries=5, request_timeout_ms=30000)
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
        kw.update(sasl_mechanism="SCRAM-SHAts Manager ARN for SCRAM creds (if not passing username/password)")
    p.add_argument("--username")
    p.add_argument("--password")
    p.add_argument("--count", type=int, default=10)
    a = p.parse_args()
    prod = make(a)
    for i in range(a.count):
        prod.send(a.topic, ("msg-%d-%d" % (i, int(time.time()))).encode())
    prod.flush()
    print("produced", a.count, "messages to", a.topic)

if __name__ == "__main__":
    main()
