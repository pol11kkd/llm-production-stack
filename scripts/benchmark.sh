#!/bin/bash
# benchmark.sh - Performance benchmark for LLM Production Stack
# Runs latency, throughput, and stress tests against vLLM and Ollama

set -euo pipefail

# Configuration
VLLM_URL="${VLLM_URL:-http://localhost:8000/v1}"
OLLAMA_URL="${OLLAMA_URL:-http://localhost:11434}"
RESULTS_DIR="benchmark_results/$(date +%Y%m%d_%H%M%S)"

# Test prompts
SHORT_PROMPT="Explain quantum computing in one sentence."
MEDIUM_PROMPT="Write a Python function that implements binary search with proper error handling and documentation."
LONG_PROMPT="Write a comprehensive guide on how to optimize LLM inference for production deployment, covering model quantization, batching strategies, caching, hardware selection, and monitoring. Include code examples for vLLM and Ollama."

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

mkdir -p "$RESULTS_DIR"

# Check if services are running
check_service() {
    local url=$1
    local name=$2
    if curl -s -f "$url" > /dev/null 2>&1; then
        log_success "$name is reachable"
        return 0
    else
        log_error "$name is not reachable at $url"
        return 1
    fi
}

# Run a single request and measure latency
run_request() {
    local url=$1
    local payload=$2
    local start_time=$(date +%s.%N)
    
    response=$(curl -s -w "\n%{http_code}" -X POST "$url" \
        -H "Content-Type: application/json" \
        -d "$payload" 2>/dev/null || echo "000")
    
    local end_time=$(date +%s.%N)
    local latency=$(echo "$end_time - $start_time" | bc -l)
    local http_code=$(echo "$response" | tail -n1)
    local body=$(echo "$response" | head -n -1)
    
    echo "$latency|$http_code|$body"
}

# Run benchmark for a specific endpoint
run_benchmark() {
    local name=$1
    local url=$1
    local payload=$2
    local iterations=${3:-10}
    local concurrent=${4:-1}
    
    log_info "Running $name benchmark: $iterations iterations, $concurrent concurrent"
    
    local results_file="$RESULTS_DIR/${name// /_}.csv"
    echo "iteration,latency,http_code,tokens_per_second" > "$results_file"
    
    local total_latency=0
    local success_count=0
    local total_tokens=0
    
    for i in $(seq 1 "$iterations"); do
        result=$(run_request "$url" "$payload")
        latency=$(echo "$result" | cut -d'|' -f1)
        http_code=$(echo "$result" | cut -d'|' -f2)
        body=$(echo "$result" | cut -d'|' -f3-)
        
        if [[ "$http_code" == "200" ]]; then
            success_count=$((success_count + 1))
            total_latency=$(echo "$total_latency + $latency" | bc -l)
            
            # Extract token count from response if possible
            tokens=$(echo "$body" | jq -r '.usage.completion_tokens // .eval_count // 0' 2>/dev/null || echo 0)
            total_tokens=$((total_tokens + tokens))
        fi
        
        echo "$i,$latency,$http_code,$tokens" >> "$results_file"
        
        # Progress
        if [[ $((i % 5)) -eq 0 ]]; then
            log_info "  Progress: $i/$iterations"
        fi
    done
    
    # Summary
    if [[ $success_count -gt 0 ]]; then
        avg_latency=$(echo "scale=3; $total_latency / $success_count" | bc -l)
        tokens_per_sec=$(echo "scale=2; $total_tokens / $total_latency" | bc -l)
        success_rate=$(echo "scale=1; $success_count * 100 / $iterations" | bc -l)
        
        log_success "$name: avg_latency=${avg_latency}s, success_rate=${success_rate}%, tokens/sec=${tokens_per_sec}"
        echo "avg_latency,success_rate,tokens_per_sec,total_tokens" > "$RESULTS_DIR/${name// /_}_summary.csv"
        echo "$avg_latency,$success_rate,$tokens_per_sec,$total_tokens" >> "$RESULTS_DIR/${name// /_}_summary.csv"
    else
        log_error "$name: All requests failed"
    fi
}

# Streaming benchmark
run_streaming_benchmark() {
    local name=$1
    local url=$1
    local payload=$2
    local iterations=${3:-5}
    
    log_info "Running $name streaming benchmark: $iterations iterations"
    
    local results_file="$RESULTS_DIR/${name// /_}_streaming.csv"
    echo "iteration,first_token_latency,total_latency,tokens_generated" > "$results_file"
    
    for i in $(seq 1 "$iterations"); do
        log_info "  Streaming test $i/$iterations"
        
        start_time=$(date +%s.%N)
        first_token_time=0
        token_count=0
        
        # Use curl with streaming
        response=$(curl -s -N -X POST "$url" \
            -H "Content-Type: application/json" \
            -d "$payload" 2>/dev/null)
        
        # For simplicity, measure total time
        end_time=$(date +%s.%N)
        total_latency=$(echo "$end_time - $start_time" | bc -l)
        
        # Estimate tokens (rough)
        tokens=$(echo "$response" | wc -w)
        
        echo "$i,0,$total_latency,$tokens" >> "$results_file"
    done
    
    log_success "$name streaming benchmark completed"
}

# Main benchmark runner
main() {
    log_info "Starting LLM Production Stack Benchmark"
    log_info "Results will be saved to: $RESULTS_DIR"
    echo ""
    
    # Check services
    log_info "Checking service availability..."
    check_service "$VLLM_URL/health" "vLLM" || exit 1
    check_service "$OLLAMA_URL/api/tags" "Ollama" || log_warning "Ollama not available, skipping Ollama tests"
    echo ""
    
    # vLLM Benchmarks
    log_info "=== vLLM Benchmarks ==="
    
    # Short prompt - latency test
    run_benchmark "vLLM Short Prompt" "$VLLM_URL/chat/completions" \
        "{\"model\": \"default\", \"messages\": [{\"role\": \"user\", \"content\": \"$SHORT_PROMPT\"}], \"max_tokens\": 100, \"temperature\": 0.7}" \
        20 1
    
    # Medium prompt
    run_benchmark "vLLM Medium Prompt" "$VLLM_URL/chat/completions" \
        "{\"model\": \"default\", \"messages\": [{\"role\": \"user\", \"content\": \"$MEDIUM_PROMPT\"}], \"max_tokens\": 500, \"temperature\": 0.7}" \
        10 1
    
    # Long prompt
    run_benchmark "vLLM Long Prompt" "$VLLM_URL/chat/completions" \
        "{\"model\": \"default\", \"messages\": [{\"role\": \"user\", \"content\": \"$LONG_PROMPT\"}], \"max_tokens\": 2000, \"temperature\": 0.7}" \
        5 1
    
    # Concurrency test
    run_benchmark "vLLM Concurrency 5" "$VLLM_URL/chat/completions" \
        "{\"model\": \"default\", \"messages\": [{\"role\": \"user\", \"content\": \"$SHORT_PROMPT\"}], \"max_tokens\": 100}" \
        20 5
    
    # Streaming test
    run_streaming_benchmark "vLLM Streaming" "$VLLM_URL/chat/completions" \
        "{\"model\": \"default\", \"messages\": [{\"role\": \"user\", \"content\": \"$MEDIUM_PROMPT\"}], \"max_tokens\": 500, \"stream\": true}" \
        5
    
    # Ollama Benchmarks (if available)
    if curl -s -f "$OLLAMA_URL/api/tags" > /dev/null 2>&1; then
        echo ""
        log_info "=== Ollama Benchmarks ==="
        
        run_benchmark "Ollama Short Prompt" "$OLLAMA_URL/api/generate" \
            "{\"model\": \"llama3:8b\", \"prompt\": \"$SHORT_PROMPT\", \"stream\": false, \"options\": {\"num_predict\": 100}}" \
            10 1
        
        run_benchmark "Ollama Medium Prompt" "$OLLAMA_URL/api/generate" \
            "{\"model\": \"llama3:8b\", \"prompt\": \"$MEDIUM_PROMPT\", \"stream\": false, \"options\": {\"num_predict\": 500}}" \
            5 1
    fi
    
    # Summary report
    echo ""
    log_info "=== Benchmark Summary ==="
    for f in "$RESULTS_DIR"/*_summary.csv; do
        if [[ -f "$f" ]]; then
            name=$(basename "$f" _summary.csv)
            cat "$f" | tail -n1 | while IFS=',' read -r latency success_rate tokens_per_sec total_tokens; do
                echo -e "${GREEN}$name:${NC} avg_latency=${latency}s, success_rate=${success_rate}%, tokens/sec=${tokens_per_sec}"
            done
        fi
    done
    
    log_success "Benchmark completed! Results saved to: $RESULTS_DIR"
    
    # Generate HTML report
    generate_html_report
}

generate_html_report() {
    local report_file="$RESULTS_DIR/report.html"
    cat > "$report_file" << EOF
<!DOCTYPE html>
<html>
<head>
    <title>LLM Stack Benchmark Report</title>
    <style>
        body { font-family: monospace; margin: 40px; background: #1a1a2e; color: #eee; }
        h1 { color: #00d4aa; }
        table { border-collapse: collapse; width: 100%; margin: 20px 0; }
        th, td { border: 1px solid #333; padding: 10px; text-align: left; }
        th { background: #16213e; }
        .pass { color: #00d4aa; }
        .fail { color: #ff4444; }
        .warn { color: #ffaa00; }
    </style>
</head>
<body>
    <h1>📊 LLM Production Stack Benchmark Report</h1>
    <p>Generated: $(date)</p>
    <p>Stack: vLLM + Ollama + Nginx + Prometheus + Grafana</p>
    
    <h2>Summary</h2>
    <table>
        <tr><th>Test</th><th>Avg Latency</th><th>Success Rate</th><th>Tokens/sec</th><th>Status</th></tr>
EOF

    for f in "$RESULTS_DIR"/*_summary.csv; do
        if [[ -f "$f" ]]; then
            name=$(basename "$f" _summary.csv)
            tail -n1 "$f" | while IFS=',' read -r latency success_rate tokens_per_sec total_tokens; do
                status="pass"
                if (( $(echo "$success_rate < 95" | bc -l) )); then status="fail"; fi
                if (( $(echo "$success_rate < 99" | bc -l) )); then status="warn"; fi
                echo "        <tr><td>$name</td><td>${latency}s</td><td>${success_rate}%</td><td>$tokens_per_sec</td><td class=\"$status\">$status</td></tr>" >> "$report_file"
            done
        fi
    done

    cat >> "$report_file" << EOF
    </table>
    
    <h2>Raw Data</h2>
    <p>CSV files available in <code>$RESULTS_DIR</code></p>
</body>
</html>
EOF

    log_success "HTML report generated: $report_file"
}

# Run main
main "$@"