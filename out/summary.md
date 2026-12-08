# Dyad orig, runner win22 / 10.0.20348.0

provider: http://10.1.0.41:3600/v1 (tap -> fake LLM). tap conns = connections that reached the provider at all; proxy log hits = requests to it that went through the system proxy. tap conns > 0 with 0 proxy hits = Dyad went around the proxy.

| scenario | system proxy | tap conns | proxy log hits | sendPrompt | error text | preview | fatal |
|---|---|---|---|---|---|---|---|
| B0-preview-control | none | 1 | 0 | completed | False | visible |  |
| B1-preview-cyrillic | none | 1 | 0 | completed | True | visible |  |
