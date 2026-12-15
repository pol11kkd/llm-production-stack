# 🚀 LLM Production Stack

> **Production-ready LLM inference infrastructure** — deploy vLLM + Ollama + monitoring in 5 minutes.

## 🎯 What's Included

| Component | Purpose |
|-----------|---------|
| **vLLM** | High-throughput OpenAI-compatible API server |
| **Ollama** | Local model management & inference |
| **Nginx** | Reverse proxy, rate limiting, SSL termination |
| **Prometheus** | Metrics collection & alerting |
| **Grafana** | Pre-built dashboards for LLM monitoring |
| **DCGM Exporter** | NVIDIA GPU metrics (temp, memory, power, utilization) |
| **Node Exporter** | System metrics (CPU, RAM, disk, network) |

## 🚀 Quick Start

```bash
# 1. Clone and configure
git clone https://github.com/yourusername/llm-production-stack
cd llm-production-stack
cp .env.example .env
# Edit .env with your settings

# 2. Deploy
./scripts/deploy.sh start

# 3. Verify
./scripts/deploy.sh status
```

## 🌐 Access Points

| Service | URL | Credentials |
|---------|-----|-------------|
| **vLLM API** | `http://localhost:8000/v1` | OpenAI-compatible |
| **Ollama API** | `http://localhost:11434` | - |
| **Nginx Proxy** | `http://localhost` | - |
| **Prometheus** | `http://localhost:9090` | - |
| **Grafana** | `http://localhost:3000` | `admin` / `$GRAFANA_PASSWORD` |
| **Node Exporter** | `http://localhost:9100/metrics` | - |
| **DCGM Exporter** | `http://localhost:9400/metrics` | - |

## 📊 Pre-built Grafana Dashboards

- **LLM Stack Overview** — Service health, throughput, latency, GPU metrics
- **vLLM Metrics** — Request latency (p50/p95/p99), queue depth, throughput
- **GPU Metrics** — Utilization, temperature, memory, power, clock speeds
- **System Metrics** — CPU, RAM, disk, network
- **Alerting** — Pre-configured Prometheus alerts

## 🛠 Management Commands

```bash
./scripts/deploy.sh start      # Start stack
./scripts/deploy.sh stop       # Stop stack
./scripts/deploy.sh restart    # Restart stack
./scripts/deploy.sh status     # Show service status & health
./scripts/deploy.sh logs       # Show all logs
./scripts/deploy.sh logs vllm  # Show vLLM logs only
./scripts/deploy.sh update     # Pull latest images & restart
./scripts/deploy.sh backup     # Backup all data
./scripts/deploy.sh restore <dir>  # Restore from backup
./scripts/deploy.sh benchmark  # Run performance benchmark
```

## 📈 Benchmarking

```bash
# Run full benchmark suite
./scripts/benchmark.sh

# Results saved to benchmark_results/YYYYMMDD_HHMMSS/
# Includes CSV data + HTML report
```

## 🔍 Monitoring & Alerting

```bash
# One-time health check
./scripts/monitor.sh

# Daemon mode (runs every 60s)
./scripts/monitor.sh --daemon 60

# Alerts via Webhook / Telegram (configure in .env)
ALERT_WEBHOOK_URL=https://hooks.slack.com/...
TELEGRAM_BOT_TOKEN=123:abc
TELEGRAM_CHAT_ID=123456789
```

### Pre-configured Alerts

| Alert | Condition | Severity |
|-------|-----------|----------|
| `VLLMDown` | vLLM health check fails | Critical |
| `VLLMHighLatency` | p95 latency > 10s | Warning |
| `VLLMExtremeLatency` | p99 latency > 30s | Critical |
| `VLLMHighErrorRate` | Error rate > 5% | Warning |
| `VLLMQueueBacklog` | Queue > 100 requests | Warning |
| `VLLMGPUOverheating` | GPU temp > 85°C | Critical |
| `VLLMGPUMemoryHigh` | GPU memory > 95% | Warning |
| `VLLMGPUUnderutilized` | GPU < 20% for 15m | Info |
| `OllamaDown` | Ollama API unreachable | Critical |
| `HighMemoryUsage` | System RAM > 90% | Warning |
| `DiskSpaceLow` | Disk < 10% free | Critical |

## 🔧 Configuration

Edit `.env` file:

```bash
# Model
VLLM_MODEL=meta-llama/Meta-Llama-3.1-8B-Instruct
VLLM_TENSOR_PARALLEL_SIZE=1
VLLM_GPU_MEMORY_UTILIZATION=0.9
VLLM_MAX_MODEL_LEN=8192

# GPU
CUDA_VISIBLE_DEVICES=all

# Auth
HF_TOKEN=your_huggingface_token
GRAFANA_PASSWORD=secure_password_here
```

## 🏗 Architecture

```
                    ┌─────────────┐
                    │   Client    │
                    └──────┬──────┘
                           │
                    ┌──────▼──────┐
                    │   Nginx     │  ← Rate limiting, SSL, routing
                    │  (Port 80)  │
                    └──────┬──────┘
          ┌───────────────┼───────────────┐
          ▼               ▼               ▼
    ┌───────────┐   ┌───────────┐   ┌───────────┐
    │   vLLM    │   │  Ollama   │   │  Nginx    │
    │ (Port     │   │ (Port     │   │  Metrics  │
    │  8000)    │   │  11434)   │   │  /metrics │
    └─────┬─────┘   └─────┬─────┘   └───────────┘
          │               │
          ▼               ▼
    ┌─────────────────────────────────┐
    │     Monitoring Stack            │
    │  Prometheus ← Node Exporter     │
    │              ← DCGM Exporter    │
    │              ← vLLM/Ollama      │
    │              ← cAdvisor         │
    │              ↓                  │
    │              Grafana            │
    └─────────────────────────────────┘
```

## 📦 Backup & Restore

```bash
# Create backup
./scripts/deploy.sh backup
# Creates: backups/YYYYMMDD_HHMMSS/

# Restore
./scripts/deploy.sh restore backups/20241214_120000
```

## 🔒 Security

- **Rate limiting**: 30 req/s per IP (API), 5 req/m (auth)
- **SSL termination**: Place certs in `./ssl/`, uncomment HTTPS block in nginx
- **Internal metrics**: Prometheus/Grafana only accessible from internal network
- **Non-root containers**: All services run as non-root users
- **Read-only filesystems**: Where possible

## 🧪 Testing

```bash
# Quick health check
./scripts/monitor.sh

# Full benchmark
./scripts/deploy.sh benchmark

# View results
cat benchmark_results/latest/vLLM_Short_Prompt_summary.csv
open benchmark_results/latest/report.html
```

## 📝 Requirements

- **Docker** 24+ with Docker Compose
- **NVIDIA GPU** with drivers 525+
- **Docker NVIDIA runtime** (`nvidia-container-toolkit`)
- **4GB+ RAM** (8GB+ recommended)
- **20GB+ disk space** for models


## 🔗 Connect With Us

- 🤖 **Telegram Shop Bot:** [@AIfreeapi_bot](https://t.me/AIfreeapi_bot)
- 📢 **Telegram Channel:** [@channel234443](https://t.me/channel234443)
- 📖 **Dev.to:** [@ai_dev_tools](https://dev.to/l_o_54c2eee843f12a844b051)
- 🐦 **X/Twitter:** [@JetSettydutx](https://x.com/JetSettydutx)
- 📝 **Hashnode:** [@aidevtools](https://hashnode.com/@aidevtools)
- 💻 **GitHub (Main):** [github.com/pol11kkd/ai-dev-tools](https://github.com/pol11kkd/ai-dev-tools)
- 🚀 **GitHub (LLM Production Stack):** [github.com/pol11kkd/llm-production-stack](https://github.com/pol11kkd/llm-production-stack)
- 💰 **GitHub (LLM Cost Calculator):** [github.com/pol11kkd/llm-cost-calculator](https://github.com/pol11kkd/llm-cost-calculator)

## 📄 License

MIT — use freely, attribution appreciated.

## 🤝 Contributing

PRs welcome! Areas for improvement:
- Additional model templates
- More alerting rules
- Additional dashboard panels
- Multi-node deployment (Docker Swarm / K8s)
- ARM64 support

---

**Built for production LLM inference** — deploy once, run forever.