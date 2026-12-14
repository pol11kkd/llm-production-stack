#!/bin/bash
# monitor.sh - Health monitoring and alerting for LLM Production Stack

set -euo pipefail

# Configuration
VLLM_URL="${VLLM_URL:-http://localhost:8000}"
OLLAMA_URL="${OLLAMA_URL:-http://localhost:11434}"
PROMETHEUS_URL="${PROMETHEUS_URL:-http://localhost:9090}"
GRAFANA_URL="${GRAFANA_URL:-http://localhost:3000}"
NGINX_URL="${NGINX_URL:-http://localhost}"

# Thresholds
LATENCY_WARN=5      # seconds
LATENCY_CRIT=15     # seconds
ERROR_RATE_WARN=0.05
ERROR_RATE_CRIT=0.15
QUEUE_WARN=50
QUEUE_CRIT=100
GPU_MEM_WARN=0.85
GPU_MEM_CRIT=0.95
GPU_TEMP_WARN=80
GPU_TEMP_CRIT=90
DISK_WARN=0.8
DISK_CRIT=0.9
MEM_WARN=0.85
MEM_CRIT=0.95

# Alert channels
WEBHOOK_URL="${ALERT_WEBHOOK_URL:-}"
TELEGRAM_BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
TELEGRAM_CHAT_ID="${TELEGRAM_CHAT_ID:-}"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[$(date '+%H:%M:%S')]${NC} $1"; }
log_success() { echo -e "${GREEN}[$(date '+%H:%M:%S')]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

send_alert() {
    local severity=$1
    local title=$2
    local message=$3
    
    local emoji
    case $severity in
        critical) emoji="🔴" ;;
        warning) emoji="🟡" ;;
        info) emoji="🔵" ;;
        *) emoji="⚪" ;;
    esac
    
    local payload="{\"text\": \"$emoji *$title*\n$message\"}"
    
    # Webhook
    if [[ -n "$WEBHOOK_URL" ]]; then
        curl -s -X POST -H "Content-Type: application/json" -d "$payload" "$WEBHOOK_URL" > /dev/null 2>&1 || true
    fi
    
    # Telegram
    if [[ -n "$TELEGRAM_BOT_TOKEN" && -n "$TELEGRAM_CHAT_ID" ]]; then
        curl -s -X POST "https://api.telegram.org/bot$TELEGRAM_BOT_TOKEN/sendMessage" \
            -d chat_id="$TELEGRAM_CHAT_ID" \
            -d text="$emoji *$title*%0A$message" \
            -d parse_mode="Markdown" > /dev/null 2>&1 || true
    fi
}

check_vllm() {
    log_info "Checking vLLM..."
    
    # Health endpoint
    if ! response=$(curl -s -f -m 10 "$VLLM_URL/health" 2>/dev/null); then
        send_alert critical "vLLM Down" "Health endpoint unreachable"
        return 1
    fi
    
    # Metrics
    if ! metrics=$(curl -s -f -m 10 "$VLLM_URL/metrics" 2>/dev/null); then
        log_warning "vLLM metrics endpoint unreachable"
    else
        # Parse key metrics
        # Request latency (p95)
        if echo "$metrics" | grep -q "vllm:request_latency_seconds_bucket"; then
            log_success "vLLM metrics available"
        fi
    fi
    
    # Test inference
    start=$(date +%s.%N)
    if response=$(curl -s -f -m 30 -X POST "$VLLM_URL/v1/chat/completions" \
        -H "Content-Type: application/json" \
        -d '{"model": "default", "messages": [{"role": "user", "content": "ping"}], "max_tokens": 5}' 2>/dev/null); then
        end=$(date +%s.%N)
        latency=$(echo "$end - $start" | bc -l)
        
        if (( $(echo "$latency > $LATENCY_CRIT" | bc -l) )); then
            send_alert critical "vLLM High Latency" "Inference latency: ${latency}s (threshold: ${LATENCY_CRIT}s)"
        elif (( $(echo "$latency > $LATENCY_WARN" | bc -l) )); then
            send_alert warning "vLLM Elevated Latency" "Inference latency: ${latency}s (threshold: ${LATENCY_WARN}s)"
        else
            log_success "vLLM inference OK (${latency}s)"
        fi
    else
        send_alert critical "vLLM Inference Failed" "Cannot complete inference request"
        return 1
    fi
    
    log_success "vLLM health check passed"
    return 0
}

check_ollama() {
    log_info "Checking Ollama..."
    
    if response=$(curl -s -f -m 10 "$OLLAMA_URL/api/tags" 2>/dev/null); then
        model_count=$(echo "$response" | jq '.models | length' 2>/dev/null || echo 0)
        if [[ $model_count -eq 0 ]]; then
            send_alert warning "Ollama No Models" "No models loaded in Ollama"
        else
            log_success "Ollama OK ($model_count models loaded)"
        fi
    else
        send_alert critical "Ollama Down" "API unreachable"
        return 1
    fi
    
    return 0
}

check_prometheus() {
    log_info "Checking Prometheus..."
    
    if response=$(curl -s -f -m 10 "$PROMETHEUS_URL/-/healthy" 2>/dev/null); then
        log_success "Prometheus healthy"
    else
        send_alert critical "Prometheus Down" "Health endpoint unreachable"
        return 1
    fi
    
    # Check targets
    if targets=$(curl -s -f -m 10 "$PROMETHEUS_URL/api/v1/targets" 2>/dev/null); then
        active=$(echo "$targets" | jq '.data.activeTargets | length' 2>/dev/null || echo 0)
        up=$(echo "$targets" | jq '[.data.activeTargets[] | select(.health=="up")] | length' 2>/dev/null || echo 0)
        down=$((active - up))
        
        if [[ $down -gt 0 ]]; then
            send_alert warning "Prometheus Targets Down" "$down out of $active targets are down"
        else
            log_success "Prometheus: $active targets up"
        fi
    fi
    
    return 0
}

check_grafana() {
    log_info "Checking Grafana..."
    
    if response=$(curl -s -f -m 10 "$GRAFANA_URL/api/health" 2>/dev/null); then
        log_success "Grafana healthy"
    else
        send_alert critical "Grafana Down" "Health endpoint unreachable"
        return 1
    fi
    
    return 0
}

check_nginx() {
    log_info "Checking Nginx..."
    
    if response=$(curl -s -f -m 10 "$NGINX_URL/health" 2>/dev/null); then
        log_success "Nginx healthy"
    else
        send_alert critical "Nginx Down" "Health endpoint unreachable"
        return 1
    fi
    
    return 0
}

check_gpu() {
    log_info "Checking GPU metrics via DCGM..."
    
    if response=$(curl -s -f -m 10 "http://localhost:9400/metrics" 2>/dev/null); then
        # GPU temperature
        temp=$(echo "$response" | grep 'dcgm_gpu_temp{' | head -1 | cut -d' ' -f2)
        if [[ -n "$temp" ]]; then
            temp_int=$(printf "%.0f" "$temp")
            if [[ $temp_int -ge $GPU_TEMP_CRIT ]]; then
                send_alert critical "GPU Overheating" "GPU temperature: ${temp_int}°C (threshold: ${GPU_TEMP_CRIT}°C)"
            elif [[ $temp_int -ge $GPU_TEMP_WARN ]]; then
                send_alert warning "GPU Temperature High" "GPU temperature: ${temp_int}°C (threshold: ${GPU_TEMP_WARN}°C)"
            fi
        fi
        
        # GPU memory
        mem_used=$(echo "$response" | grep 'dcgm_gpu_memory_used{' | head -1 | cut -d' ' -f2)
        mem_total=$(echo "$response" | grep 'dcgm_gpu_memory_total{' | head -1 | cut -d' ' -f2)
        if [[ -n "$mem_used" && -n "$mem_total" && "$mem_total" != "0" ]]; then
            mem_pct=$(echo "scale=2; $mem_used / $mem_total" | bc -l)
            mem_pct_int=$(printf "%.0f" $(echo "$mem_pct * 100" | bc -l))
            if (( $(echo "$mem_pct > $GPU_MEM_CRIT" | bc -l) )); then
                send_alert critical "GPU Memory Critical" "GPU memory: ${mem_pct_int}% (threshold: ${GPU_MEM_CRIT}%)"
            elif (( $(echo "$mem_pct > $GPU_MEM_WARN" | bc -l) )); then
                send_alert warning "GPU Memory High" "GPU memory: ${mem_pct_int}% (threshold: ${GPU_MEM_WARN}%)"
            fi
        fi
        
        log_success "GPU metrics OK"
    else
        log_warning "DCGM exporter unreachable"
    fi
    
    return 0
}

check_system() {
    log_info "Checking system resources..."
    
    # Disk space
    df_output=$(df -h / | tail -1)
    disk_pct=$(echo "$df_output" | awk '{print $5}' | sed 's/%//')
    if [[ $disk_pct -ge $((DISK_CRIT * 100)) ]]; then
        send_alert critical "Disk Space Critical" "Root disk: ${disk_pct}% used (threshold: ${DISK_CRIT}%)"
    elif [[ $disk_pct -ge $((DISK_WARN * 100)) ]]; then
        send_alert warning "Disk Space High" "Root disk: ${disk_pct}% used (threshold: ${DISK_WARN}%)"
    fi
    
    # Memory
    mem_info=$(free | grep Mem)
    mem_total=$(echo "$mem_info" | awk '{print $2}')
    mem_avail=$(echo "$mem_info" | awk '{print $7}')
    mem_pct=$(echo "scale=2; ($mem_total - $mem_avail) / $mem_total" | bc -l)
    mem_pct_int=$(printf "%.0f" $(echo "$mem_pct * 100" | bc -l))
    if (( $(echo "$mem_pct > $MEM_CRIT" | bc -l) )); then
        send_alert critical "Memory Critical" "System memory: ${mem_pct_int}% used (threshold: ${MEM_CRIT}%)"
    elif (( $(echo "$mem_pct > $MEM_WARN" | bc -l) )); then
        send_alert warning "Memory High" "System memory: ${mem_pct_int}% used (threshold: ${MEM_WARN}%)"
    fi
    
    log_success "System resources OK"
    return 0
}

check_docker() {
    log_info "Checking Docker containers..."
    
    containers=("llm-stack-vllm" "llm-stack-ollama" "llm-stack-nginx" "llm-stack-prometheus" "llm-stack-grafana" "llm-stack-node-exporter" "llm-stack-dcgm-exporter")
    down=0
    
    for container in "${containers[@]}"; do
        if ! docker ps --format '{{.Names}}' | grep -q "^${container}$"; then
            send_alert critical "Container Down" "Container $container is not running"
            down=$((down + 1))
        fi
    done
    
    if [[ $down -eq 0 ]]; then
        log_success "All containers running"
    fi
    
    return 0
}

# Main monitoring loop
main() {
    log_info "Starting health check..."
    
    local failed=0
    
    check_docker || failed=$((failed + 1))
    check_vllm || failed=$((failed + 1))
    check_ollama || failed=$((failed + 1))
    check_prometheus || failed=$((failed + 1))
    check_grafana || failed=$((failed + 1))
    check_nginx || failed=$((failed + 1))
    check_gpu || failed=$((failed + 1))
    check_system || failed=$((failed + 1))
    
    echo ""
    if [[ $failed -eq 0 ]]; then
        log_success "All health checks passed ✓"
    else
        log_error "$failed health check(s) failed"
        exit 1
    fi
}

# Run once or daemon mode
if [[ "${1:-}" == "--daemon" ]]; then
    interval=${2:-60}
    log_info "Starting daemon mode (interval: ${interval}s)..."
    while true; do
        main
        sleep "$interval"
    done
else
    main
fi