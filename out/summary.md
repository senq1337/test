# Dyad orig, runner win22 / 10.0.20348.0

provider: http://172.21.176.1:3600/v1 (tap -> fake LLM). tap conns = connections that reached the provider at all; proxy log hits = requests to it that went through the system proxy. tap conns > 0 with 0 proxy hits = Dyad went around the proxy.

| scenario | system proxy | tap conns | proxy log hits | sendPrompt | error text | preview | fatal |
|---|---|---|---|---|---|---|---|
| A3-env-proxy | none | 1 | 1 | completed | False |  |  |
