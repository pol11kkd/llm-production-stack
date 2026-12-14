#!/bin/bash
# deploy.sh - One-command deployment for LLM Production Stack
# Usage: ./deploy.sh [start|stop|restart|status|logs|update|backup|restore]

set -euo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
COMPOSE_FILE="docker/docker-compose.yml"
ENV_FILE=".env"
PROJECT_NAME="llm-stack"

# Helper functions
log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

check_requirements() {
    log_info "Checking requirements..."
    
    # Check Docker
    if ! command -v docker &> /dev/null; then
        log_error "Docker not found. Please install Docker first."
        exit 1
    fi
    
    # Check Docker Compose
    if ! command -v docker-compose &> /dev/null && ! docker compose version &> /dev/null; then
        log_error "Docker Compose not found. Please install Docker Compose."
        exit 1
    fi
    
    # Check NVIDIA runtime
    if ! docker info | grep -q nvidia; then
        log_warning "NVIDIA runtime not detected. GPU acceleration may not work."
    fi
    
    # Check .env file
    if [[ ! -f "$ENV_FILE" ]]; then
        log_warning ".env file not found. Creating from template..."
        cp .env.example "$ENV_FILE" 2>/dev/null || create_env_template
        log_warning "Please edit $ENV_FILE with your configuration before starting."
    fi
    
    log_success "Requirements check passed"
}

create_env_template() {
    cat > "$ENV_FILE" << 'EOF'
# LLM Production Stack - Environment Configuration

# ============ Model Configuration ============
# vLLM model (HuggingFace model ID or local path)
VLLM_MODEL=meta-llama/Meta-Llama-3.1-8B-Instruct
VLLM_TENSOR_PARALLEL_SIZE=1
VLLM_GPU_MEMORY_UTILIZATION=0.9
VLLM_MAX_MODEL_LEN=8192
VLLM_DTYPE=auto
VLLM_PORT=8000
VLLM_HOST=0.0.0.0

# Ollama
OLLAMA_PORT=11434

# ============ Authentication ============
# HuggingFace token for private models
HF_TOKEN=your_hf_token_here

# Grafana
GRAFANA_USER=admin
GRAFANA_PASSWORD=change_me_secure_password

# ============ GPU Configuration ============
# Comma-separated GPU IDs (e.g., "0,1" for multi-GPU)
CUDA_VISIBLE_DEVICES=all

# ============ Monitoring ============
# Grafana subpath (if using reverse proxy)
# GF_SERVER_ROOT_URL=https://your-domain.com/grafana

# ============ SSL (optional) ============
# Place cert.pem and key.pem in ./ssl/ directory
# Uncomment HTTPS server block in nginx/nginx.conf
EOF
}

cmd_start() {
    log_info "Starting LLM Production Stack..."
    check_requirements
    
    # Create necessary directories
    mkdir -p logs/{vllm,ollama,nginx,grafana} models ssl
    
    # Pull latest images
    log_info "Pulling latest images..."
    docker-compose -f "$COMPOSE_FILE" pull
    
    # Start services
    log_info "Starting services..."
    docker-compose -f "$COMPOSE_FILE" up -d
    
    # Wait for health checks
    log_info "Waiting for services to be healthy..."
    sleep 10
    
    # Check status
    cmd_status
    
    log_success "LLM Production Stack started!"
    log_info "Access points:"
    echo "  vLLM API:      http://localhost:8000/v1"
    echo "  Ollama API:    http://localhost:11434"
    echo "  Nginx Proxy:   http://localhost"
    echo "  Prometheus:    http://localhost:9090"
    echo "  Grafana:       http://localhost:3000 (admin / \$GRAFANA_PASSWORD)"
    echo "  Node Exporter: http://localhost:9100/metrics"
    echo "  DCGM Exporter: http://localhost:9400/metrics"
}

cmd_stop() {
    log_info "Stopping LLM Production Stack..."
    docker-compose -f "$COMPOSE_FILE" down
    log_success "Stack stopped"
}

cmd_restart() {
    log_info "Restarting LLM Production Stack..."
    cmd_stop
    sleep 3
    cmd_start
}

cmd_status() {
    log_info "Service Status:"
    docker-compose -f "$COMPOSE_FILE" ps
    
    echo ""
    log_info "Health Checks:"
    for service in vllm ollama nginx prometheus grafana; do
        if docker-compose -f "$COMPOSE_FILE" ps "$service" | grep -q "Up"; then
            health=$(docker inspect --format='{{.State.Health.Status}}' "llm-stack-$service" 2>/dev/null || echo "no-healthcheck")
            echo -e "  $service: ${GREEN}Up${NC} (health: $health)"
        else
            echo -e "  $service: ${RED}Down${NC}"
        fi
    done
}

cmd_logs() {
    local service=${1:-}
    if [[ -n "$service" ]]; then
        docker-compose -f "$COMPOSE_FILE" logs -f --tail=100 "$service"
    else
        docker-compose -f "$COMPOSE_FILE" logs -f --tail=50
    fi
}

cmd_update() {
    log_info "Updating LLM Production Stack..."
    docker-compose -f "$COMPOSE_FILE" pull
    docker-compose -f "$COMPOSE_FILE" up -d --remove-orphans
    log_success "Stack updated"
}

cmd_backup() {
    local backup_dir="backups/$(date +%Y%m%d_%H%M%S)"
    log_info "Creating backup in $backup_dir..."
    mkdir -p "$backup_dir"
    
    # Backup volumes
    docker run --rm -v llm-stack_vllm_cache:/data -v "$(pwd)/$backup_dir":/backup alpine tar czf /backup/vllm_cache.tar.gz -C /data .
    docker run --rm -v llm-stack_ollama_models:/data -v "$(pwd)/$backup_dir":/backup alpine tar czf /backup/ollama_models.tar.gz -C /data .
    docker run --rm -v llm-stack_prometheus_data:/data -v "$(pwd)/$backup_dir":/backup alpine tar czf /backup/prometheus_data.tar.gz -C /data .
    docker run --rm -v llm-stack_grafana_data:/data -v "$(pwd)/$backup_dir":/backup alpine tar czf /backup/grafana_data.tar.gz -C /data .
    
    # Backup config
    cp -r docker nginx prometheus grafana "$backup_dir/"
    cp "$ENV_FILE" "$backup_dir/.env"
    
    log_success "Backup created: $backup_dir"
}

cmd_restore() {
    local backup_dir=${1:-}
    if [[ -z "$backup_dir" || ! -d "$backup_dir" ]]; then
        log_error "Usage: $0 restore <backup_directory>"
        exit 1
    fi
    
    log_warning "This will restore from $backup_dir. Continue? (y/N)"
    read -r confirm
    if [[ "$confirm" != "y" ]]; then
        log_info "Restore cancelled"
        exit 0
    fi
    
    log_info "Restoring from $backup_dir..."
    
    # Stop stack
    cmd_stop
    
    # Restore volumes
    docker run --rm -v llm-stack_vllm_cache:/data -v "$(pwd)/$backup_dir":/backup alpine tar xzf /backup/vllm_cache.tar.gz -C /data
    docker run --rm -v llm-stack_ollama_models:/data -v "$(pwd)/$backup_dir":/backup alpine tar xzf /backup/ollama_models.tar.gz -C /data
    docker run --rm -v llm-stack_prometheus_data:/data -v "$(pwd)/$backup_dir":/backup alpine tar xzf /backup/prometheus_data.tar.gz -C /data
    docker run --rm -v llm-stack_grafana_data:/data -v "$(pwd)/$backup_dir":/backup alpine tar xzf /backup/grafana_data.tar.gz -C /data
    
    # Restore config
    cp "$backup_dir/.env" "$ENV_FILE"
    
    # Start stack
    cmd_start
    
    log_success "Restore completed"
}

cmd_benchmark() {
    log_info "Running benchmark..."
    ./scripts/benchmark.sh
}

# Main command dispatcher
case "${1:-}" in
    start)
        cmd_start
        ;;
    stop)
        cmd_stop
        ;;
    restart)
        cmd_restart
        ;;
    status)
        cmd_status
        ;;
    logs)
        cmd_logs "${2:-}"
        ;;
    update)
        cmd_update
        ;;
    backup)
        cmd_backup
        ;;
    restore)
        cmd_restore "${2:-}"
        ;;
    benchmark)
        cmd_benchmark
        ;;
    *)
        echo "Usage: $0 {start|stop|restart|status|logs [service]|update|backup|restore <dir>|benchmark}"
        echo ""
        echo "Commands:"
        echo "  start     - Start the stack"
        echo "  stop      - Stop the stack"
        echo "  restart   - Restart the stack"
        echo "  status    - Show service status and health"
        echo "  logs      - Show logs (optionally for specific service)"
        echo "  update    - Pull latest images and restart"
        echo "  backup    - Create backup of all data"
        echo "  restore   - Restore from backup directory"
        echo "  benchmark - Run performance benchmark"
        exit 1
        ;;
esac