// =============================================================================
// UFRGS - Instituto de Informatica - INF01146 (Avaliacao de Desempenho)
// Trabalho Final - Etapa 3
// Autor: Guilherme Martins Mulazzani
//
// Benchmark C++17 para avaliacao de estruturas de dados espaciais 2D
// cruzadas com layouts de memoria AoS (Array of Structures, 64B/entidade)
// vs. SoA (Structure of Arrays, vetores paralelos contiguos).
//
// Estruturas: quadtree, bvh (real com AABBs), spatial_hash (CSR), bruteforce
// Layouts:    aos, soa
// Distribs:   uniform, clustered
// Suporte a:  warm-up, separacao build/query e controle nativo de perf stat
//             (--delay=-1 --control=fifo:ctl,ack).
// =============================================================================

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <fcntl.h>
#include <iomanip>
#include <iostream>
#include <limits>
#include <numeric>
#include <random>
#include <stdexcept>
#include <string>
#include <unistd.h>
#include <vector>

// -----------------------------------------------------------------------------
// 1. Definicao de Entidades (64 bytes = 1 linha de cache no layout AoS)
// -----------------------------------------------------------------------------
struct alignas(64) EntityAoS {
    // Campos quentes (acessados na consulta espacial)
    float x;
    float y;
    int32_t id;
    // Campos frios tipicos de um motor de jogos (fisica, render, IA, estado)
    float vx, vy, ax, ay;
    float mass, radius, hp, rot, scale;
    uint32_t flags, team, state, tag;
};
static_assert(sizeof(EntityAoS) == 64, "EntityAoS deve ocupar exatamente 64 bytes (1 cache line)");

struct EntitiesSoA {
    std::vector<float> x, y;
    std::vector<int32_t> id;
    std::vector<float> vx, vy, ax, ay;
    std::vector<float> mass, radius, hp, rot, scale;
    std::vector<uint32_t> flags, team, state, tag;

    explicit EntitiesSoA(size_t n = 0) { resize(n); }

    void resize(size_t n) {
        x.resize(n); y.resize(n); id.resize(n);
        vx.resize(n); vy.resize(n); ax.resize(n); ay.resize(n);
        mass.resize(n); radius.resize(n); hp.resize(n); rot.resize(n); scale.resize(n);
        flags.resize(n); team.resize(n); state.resize(n); tag.resize(n);
    }

    static EntitiesSoA fromAoS(const std::vector<EntityAoS>& src) {
        EntitiesSoA s(src.size());
        for (size_t i = 0; i < src.size(); ++i) {
            s.x[i] = src[i].x; s.y[i] = src[i].y; s.id[i] = src[i].id;
            s.vx[i] = src[i].vx; s.vy[i] = src[i].vy; s.ax[i] = src[i].ax; s.ay[i] = src[i].ay;
            s.mass[i] = src[i].mass; s.radius[i] = src[i].radius; s.hp[i] = src[i].hp;
            s.rot[i] = src[i].rot; s.scale[i] = src[i].scale;
            s.flags[i] = src[i].flags; s.team[i] = src[i].team;
            s.state[i] = src[i].state; s.tag[i] = src[i].tag;
        }
        return s;
    }
};

// Teste exato de intersecao Circulo vs. AABB
static inline bool circleIntersectsAABB(float qx, float qy, float r2,
                                        float minX, float minY, float maxX, float maxY) {
    float cx = std::clamp(qx, minX, maxX);
    float cy = std::clamp(qy, minY, maxY);
    float dx = qx - cx;
    float dy = qy - cy;
    return (dx * dx + dy * dy) <= r2;
}

// -----------------------------------------------------------------------------
// 2. Controle sincronizado do Linux perf stat (--control=fifo:ctl,ack)
// -----------------------------------------------------------------------------
class PerfController {
    int ctl_fd_ = -1;
    int ack_fd_ = -1;
    bool active_ = false;
public:
    PerfController(const std::string& ctl_path, const std::string& ack_path) {
        if (!ctl_path.empty() && !ack_path.empty()) {
            ctl_fd_ = ::open(ctl_path.c_str(), O_WRONLY);
            ack_fd_ = ::open(ack_path.c_str(), O_RDONLY);
            if (ctl_fd_ >= 0 && ack_fd_ >= 0) {
                active_ = true;
            }
        }
    }
    ~PerfController() {
        if (ctl_fd_ >= 0) ::close(ctl_fd_);
        if (ack_fd_ >= 0) ::close(ack_fd_);
    }
    void send(const char* cmd) {
        if (!active_) return;
        ssize_t n = ::write(ctl_fd_, cmd, std::strlen(cmd));
        (void)n;
        char buf[16];
        ssize_t r = ::read(ack_fd_, buf, sizeof(buf));
        (void)r;
    }
    void enable()  { send("enable\n"); }
    void disable() { send("disable\n"); }
};

// -----------------------------------------------------------------------------
// 3. Estrutura 0: Brute-Force (Oraculo de corretude e baseline O(N))
// -----------------------------------------------------------------------------
class BruteForceAoS {
    std::vector<EntityAoS> ents_;
public:
    void build(const std::vector<EntityAoS>& src) { ents_ = src; }
    int64_t query(float qx, float qy, float r2) const {
        int64_t count = 0;
        const size_t n = ents_.size();
        for (size_t i = 0; i < n; ++i) {
            float dx = ents_[i].x - qx;
            float dy = ents_[i].y - qy;
            count += ((dx * dx + dy * dy) <= r2);
        }
        return count;
    }
};

class BruteForceSoA {
    std::vector<float> xs_, ys_;
    std::vector<int32_t> ids_;
public:
    void build(const EntitiesSoA& src) {
        xs_ = src.x;
        ys_ = src.y;
        ids_ = src.id;
    }
    int64_t query(float qx, float qy, float r2) const {
        int64_t count = 0;
        const size_t n = xs_.size();
        const float* __restrict px = xs_.data();
        const float* __restrict py = ys_.data();
        for (size_t i = 0; i < n; ++i) {
            float dx = px[i] - qx;
            float dy = py[i] - qy;
            count += ((dx * dx + dy * dy) <= r2);
        }
        return count;
    }
};

// -----------------------------------------------------------------------------
// 4. Estrutura 1: QuadTree (Particionamento disjunto, maxCap=32, maxDepth=16)
//    Topologia 100% identica entre AoS e SoA; muda apenas o layout nas folhas.
// -----------------------------------------------------------------------------
static constexpr int QT_MAX_CAP   = 32;
static constexpr int QT_MAX_DEPTH = 16;

struct QuadTreeNodeAoS {
    float minX, minY, maxX, maxY;
    int depth;
    bool isLeaf = true;
    QuadTreeNodeAoS* children[4] = {nullptr, nullptr, nullptr, nullptr};
    std::vector<EntityAoS> ents;

    QuadTreeNodeAoS(float x1, float y1, float x2, float y2, int d)
        : minX(x1), minY(y1), maxX(x2), maxY(y2), depth(d) {}

    ~QuadTreeNodeAoS() {
        for (int i = 0; i < 4; ++i) delete children[i];
    }
};

class QuadTreeAoS {
    QuadTreeNodeAoS* root_ = nullptr;
    float worldSize_;

    static inline int childIndex(float x, float y, float midX, float midY) {
        return (x >= midX ? 1 : 0) | (y >= midY ? 2 : 0);
    }

    void subdivide(QuadTreeNodeAoS* node) {
        float midX = 0.5f * (node->minX + node->maxX);
        float midY = 0.5f * (node->minY + node->maxY);
        int nd = node->depth + 1;
        node->children[0] = new QuadTreeNodeAoS(node->minX, node->minY, midX, midY, nd);
        node->children[1] = new QuadTreeNodeAoS(midX, node->minY, node->maxX, midY, nd);
        node->children[2] = new QuadTreeNodeAoS(node->minX, midY, midX, node->maxY, nd);
        node->children[3] = new QuadTreeNodeAoS(midX, midY, node->maxX, node->maxY, nd);
        node->isLeaf = false;

        for (const auto& e : node->ents) {
            int q = childIndex(e.x, e.y, midX, midY);
            node->children[q]->ents.push_back(e);
        }
        node->ents.clear();
        node->ents.shrink_to_fit();
    }

    void insert(const EntityAoS& e, QuadTreeNodeAoS* node) {
        while (!node->isLeaf) {
            float midX = 0.5f * (node->minX + node->maxX);
            float midY = 0.5f * (node->minY + node->maxY);
            node = node->children[childIndex(e.x, e.y, midX, midY)];
        }
        if (node->ents.size() < static_cast<size_t>(QT_MAX_CAP) || node->depth >= QT_MAX_DEPTH) {
            node->ents.push_back(e);
            return;
        }
        subdivide(node);
        float midX = 0.5f * (node->minX + node->maxX);
        float midY = 0.5f * (node->minY + node->maxY);
        insert(e, node->children[childIndex(e.x, e.y, midX, midY)]);
    }

    void queryNode(float qx, float qy, float r2, const QuadTreeNodeAoS* node, int64_t& count) const {
        if (!circleIntersectsAABB(qx, qy, r2, node->minX, node->minY, node->maxX, node->maxY)) {
            return;
        }
        if (node->isLeaf) {
            const size_t n = node->ents.size();
            for (size_t i = 0; i < n; ++i) {
                float dx = node->ents[i].x - qx;
                float dy = node->ents[i].y - qy;
                count += ((dx * dx + dy * dy) <= r2);
            }
        } else {
            for (int i = 0; i < 4; ++i) {
                queryNode(qx, qy, r2, node->children[i], count);
            }
        }
    }

public:
    explicit QuadTreeAoS(float worldSize) : worldSize_(worldSize) {}
    ~QuadTreeAoS() { delete root_; }

    void build(const std::vector<EntityAoS>& src) {
        delete root_;
        root_ = new QuadTreeNodeAoS(0.0f, 0.0f, worldSize_, worldSize_, 0);
        for (const auto& e : src) insert(e, root_);
    }

    int64_t query(float qx, float qy, float r2) const {
        int64_t count = 0;
        queryNode(qx, qy, r2, root_, count);
        return count;
    }
};

struct QuadTreeNodeSoA {
    float minX, minY, maxX, maxY;
    int depth;
    bool isLeaf = true;
    QuadTreeNodeSoA* children[4] = {nullptr, nullptr, nullptr, nullptr};
    std::vector<float> xs, ys;
    std::vector<int32_t> ids;

    QuadTreeNodeSoA(float x1, float y1, float x2, float y2, int d)
        : minX(x1), minY(y1), maxX(x2), maxY(y2), depth(d) {}

    ~QuadTreeNodeSoA() {
        for (int i = 0; i < 4; ++i) delete children[i];
    }
};

class QuadTreeSoA {
    QuadTreeNodeSoA* root_ = nullptr;
    float worldSize_;

    static inline int childIndex(float x, float y, float midX, float midY) {
        return (x >= midX ? 1 : 0) | (y >= midY ? 2 : 0);
    }

    void subdivide(QuadTreeNodeSoA* node) {
        float midX = 0.5f * (node->minX + node->maxX);
        float midY = 0.5f * (node->minY + node->maxY);
        int nd = node->depth + 1;
        node->children[0] = new QuadTreeNodeSoA(node->minX, node->minY, midX, midY, nd);
        node->children[1] = new QuadTreeNodeSoA(midX, node->minY, node->maxX, midY, nd);
        node->children[2] = new QuadTreeNodeSoA(node->minX, midY, midX, node->maxY, nd);
        node->children[3] = new QuadTreeNodeSoA(midX, midY, node->maxX, node->maxY, nd);
        node->isLeaf = false;

        for (size_t i = 0; i < node->xs.size(); ++i) {
            int q = childIndex(node->xs[i], node->ys[i], midX, midY);
            node->children[q]->xs.push_back(node->xs[i]);
            node->children[q]->ys.push_back(node->ys[i]);
            node->children[q]->ids.push_back(node->ids[i]);
        }
        node->xs.clear(); node->xs.shrink_to_fit();
        node->ys.clear(); node->ys.shrink_to_fit();
        node->ids.clear(); node->ids.shrink_to_fit();
    }

    void insert(float x, float y, int32_t id, QuadTreeNodeSoA* node) {
        while (!node->isLeaf) {
            float midX = 0.5f * (node->minX + node->maxX);
            float midY = 0.5f * (node->minY + node->maxY);
            node = node->children[childIndex(x, y, midX, midY)];
        }
        if (node->xs.size() < static_cast<size_t>(QT_MAX_CAP) || node->depth >= QT_MAX_DEPTH) {
            node->xs.push_back(x);
            node->ys.push_back(y);
            node->ids.push_back(id);
            return;
        }
        subdivide(node);
        float midX = 0.5f * (node->minX + node->maxX);
        float midY = 0.5f * (node->minY + node->maxY);
        insert(x, y, id, node->children[childIndex(x, y, midX, midY)]);
    }

    void queryNode(float qx, float qy, float r2, const QuadTreeNodeSoA* node, int64_t& count) const {
        if (!circleIntersectsAABB(qx, qy, r2, node->minX, node->minY, node->maxX, node->maxY)) {
            return;
        }
        if (node->isLeaf) {
            const size_t n = node->xs.size();
            const float* __restrict px = node->xs.data();
            const float* __restrict py = node->ys.data();
            for (size_t i = 0; i < n; ++i) {
                float dx = px[i] - qx;
                float dy = py[i] - qy;
                count += ((dx * dx + dy * dy) <= r2);
            }
        } else {
            for (int i = 0; i < 4; ++i) {
                queryNode(qx, qy, r2, node->children[i], count);
            }
        }
    }

public:
    explicit QuadTreeSoA(float worldSize) : worldSize_(worldSize) {}
    ~QuadTreeSoA() { delete root_; }

    void build(const EntitiesSoA& src) {
        delete root_;
        root_ = new QuadTreeNodeSoA(0.0f, 0.0f, worldSize_, worldSize_, 0);
        const size_t n = src.x.size();
        for (size_t i = 0; i < n; ++i) insert(src.x[i], src.y[i], src.id[i], root_);
    }

    int64_t query(float qx, float qy, float r2) const {
        int64_t count = 0;
        queryNode(qx, qy, r2, root_, count);
        return count;
    }
};

// -----------------------------------------------------------------------------
// 5. Estrutura 2: BVH Real Contigua com AABBs (Top-Down mediana no maior eixo)
//    Nos em vetor linear contiguo; travessia iterativa em pilha fixa.
//    Topologia de arvore 100% identica entre AoS e SoA.
// -----------------------------------------------------------------------------
static constexpr int BVH_MAX_LEAF = 32;

struct BVHNode {
    float minX, minY, maxX, maxY;
    int32_t left;   // indice do filho esquerdo (interno) ou start (folha)
    int32_t right;  // indice do filho direito  (interno) ou count (folha)
    int32_t isLeaf;
    int32_t pad;
};
static_assert(sizeof(BVHNode) == 32, "BVHNode compacto de 32 bytes");

static int32_t buildBVHRecursive(std::vector<BVHNode>& nodes,
                                 std::vector<int32_t>& order,
                                 const float* xs, const float* ys,
                                 int32_t start, int32_t end) {
    float minX = std::numeric_limits<float>::max();
    float minY = std::numeric_limits<float>::max();
    float maxX = std::numeric_limits<float>::lowest();
    float maxY = std::numeric_limits<float>::lowest();
    for (int32_t i = start; i < end; ++i) {
        int32_t idx = order[i];
        minX = std::min(minX, xs[idx]);
        minY = std::min(minY, ys[idx]);
        maxX = std::max(maxX, xs[idx]);
        maxY = std::max(maxY, ys[idx]);
    }

    int32_t nodeIdx = static_cast<int32_t>(nodes.size());
    nodes.push_back({minX, minY, maxX, maxY, start, end - start, 1, 0});

    int32_t count = end - start;
    if (count <= BVH_MAX_LEAF) {
        return nodeIdx;
    }

    bool splitX = (maxX - minX) >= (maxY - minY);
    int32_t mid = start + count / 2;
    if (splitX) {
        std::nth_element(order.begin() + start, order.begin() + mid, order.begin() + end,
                         [xs](int32_t a, int32_t b) { return xs[a] < xs[b]; });
    } else {
        std::nth_element(order.begin() + start, order.begin() + mid, order.begin() + end,
                         [ys](int32_t a, int32_t b) { return ys[a] < ys[b]; });
    }

    int32_t leftChild  = buildBVHRecursive(nodes, order, xs, ys, start, mid);
    int32_t rightChild = buildBVHRecursive(nodes, order, xs, ys, mid, end);
    nodes[nodeIdx].left   = leftChild;
    nodes[nodeIdx].right  = rightChild;
    nodes[nodeIdx].isLeaf = 0;
    return nodeIdx;
}

class BVHAoS {
    std::vector<BVHNode> nodes_;
    std::vector<EntityAoS> ordered_;
public:
    void build(const std::vector<EntityAoS>& src) {
        const int32_t n = static_cast<int32_t>(src.size());
        nodes_.clear();
        nodes_.reserve(2 * n / BVH_MAX_LEAF + 16);
        std::vector<int32_t> order(n);
        std::iota(order.begin(), order.end(), 0);
        std::vector<float> tmpX(n), tmpY(n);
        for (int32_t i = 0; i < n; ++i) { tmpX[i] = src[i].x; tmpY[i] = src[i].y; }

        buildBVHRecursive(nodes_, order, tmpX.data(), tmpY.data(), 0, n);

        ordered_.resize(n);
        for (int32_t i = 0; i < n; ++i) ordered_[i] = src[order[i]];
    }

    int64_t query(float qx, float qy, float r2) const {
        if (nodes_.empty()) return 0;
        int64_t count = 0;
        int32_t stack[64];
        int sp = 0;
        stack[sp++] = 0;
        const BVHNode* nptr = nodes_.data();
        const EntityAoS* eptr = ordered_.data();

        while (sp > 0) {
            const BVHNode& node = nptr[stack[--sp]];
            if (!circleIntersectsAABB(qx, qy, r2, node.minX, node.minY, node.maxX, node.maxY)) {
                continue;
            }
            if (node.isLeaf) {
                int32_t end = node.left + node.right;
                for (int32_t i = node.left; i < end; ++i) {
                    float dx = eptr[i].x - qx;
                    float dy = eptr[i].y - qy;
                    count += ((dx * dx + dy * dy) <= r2);
                }
            } else {
                stack[sp++] = node.right;
                stack[sp++] = node.left;
            }
        }
        return count;
    }
};

class BVHSoA {
    std::vector<BVHNode> nodes_;
    std::vector<float> ox_, oy_;
    std::vector<int32_t> oid_;
public:
    void build(const EntitiesSoA& src) {
        const int32_t n = static_cast<int32_t>(src.x.size());
        nodes_.clear();
        nodes_.reserve(2 * n / BVH_MAX_LEAF + 16);
        std::vector<int32_t> order(n);
        std::iota(order.begin(), order.end(), 0);

        buildBVHRecursive(nodes_, order, src.x.data(), src.y.data(), 0, n);

        ox_.resize(n); oy_.resize(n); oid_.resize(n);
        for (int32_t i = 0; i < n; ++i) {
            int32_t idx = order[i];
            ox_[i]  = src.x[idx];
            oy_[i]  = src.y[idx];
            oid_[i] = src.id[idx];
        }
    }

    int64_t query(float qx, float qy, float r2) const {
        if (nodes_.empty()) return 0;
        int64_t count = 0;
        int32_t stack[64];
        int sp = 0;
        stack[sp++] = 0;
        const BVHNode* nptr = nodes_.data();
        const float* __restrict px = ox_.data();
        const float* __restrict py = oy_.data();

        while (sp > 0) {
            const BVHNode& node = nptr[stack[--sp]];
            if (!circleIntersectsAABB(qx, qy, r2, node.minX, node.minY, node.maxX, node.maxY)) {
                continue;
            }
            if (node.isLeaf) {
                int32_t end = node.left + node.right;
                for (int32_t i = node.left; i < end; ++i) {
                    float dx = px[i] - qx;
                    float dy = py[i] - qy;
                    count += ((dx * dx + dy * dy) <= r2);
                }
            } else {
                stack[sp++] = node.right;
                stack[sp++] = node.left;
            }
        }
        return count;
    }
};

// -----------------------------------------------------------------------------
// 6. Estrutura 3: Spatial Hash em Grade Uniforme Contigua (CSR)
//    Mesma grade, mesmo cellSize e mesma ordem de entidades entre AoS e SoA.
// -----------------------------------------------------------------------------
class SpatialHashAoS {
    float cellSize_;
    float invCellSize_;
    int gridDim_;
    std::vector<int32_t> cellStart_;
    std::vector<EntityAoS> ordered_;

    inline int cellIdx(float x, float y) const {
        int cx = std::clamp(static_cast<int>(x * invCellSize_), 0, gridDim_ - 1);
        int cy = std::clamp(static_cast<int>(y * invCellSize_), 0, gridDim_ - 1);
        return cy * gridDim_ + cx;
    }
public:
    SpatialHashAoS(float worldSize, float cellSize)
        : cellSize_(cellSize), invCellSize_(1.0f / cellSize),
          gridDim_(std::max(1, static_cast<int>(std::ceil(worldSize / cellSize)))) {}

    void build(const std::vector<EntityAoS>& src) {
        const size_t n = src.size();
        const int numCells = gridDim_ * gridDim_;
        std::vector<int32_t> counts(numCells, 0);
        for (size_t i = 0; i < n; ++i) counts[cellIdx(src[i].x, src[i].y)]++;

        cellStart_.assign(numCells + 1, 0);
        for (int c = 0; c < numCells; ++c) cellStart_[c + 1] = cellStart_[c] + counts[c];

        std::vector<int32_t> writePos = cellStart_;
        ordered_.resize(n);
        for (size_t i = 0; i < n; ++i) {
            int c = cellIdx(src[i].x, src[i].y);
            ordered_[writePos[c]++] = src[i];
        }
    }

    int64_t query(float qx, float qy, float r, float r2) const {
        int64_t count = 0;
        int minCx = std::clamp(static_cast<int>((qx - r) * invCellSize_), 0, gridDim_ - 1);
        int maxCx = std::clamp(static_cast<int>((qx + r) * invCellSize_), 0, gridDim_ - 1);
        int minCy = std::clamp(static_cast<int>((qy - r) * invCellSize_), 0, gridDim_ - 1);
        int maxCy = std::clamp(static_cast<int>((qy + r) * invCellSize_), 0, gridDim_ - 1);
        const EntityAoS* eptr = ordered_.data();

        for (int cy = minCy; cy <= maxCy; ++cy) {
            int rowBase = cy * gridDim_;
            for (int cx = minCx; cx <= maxCx; ++cx) {
                int c = rowBase + cx;
                int32_t s = cellStart_[c];
                int32_t e = cellStart_[c + 1];
                for (int32_t i = s; i < e; ++i) {
                    float dx = eptr[i].x - qx;
                    float dy = eptr[i].y - qy;
                    count += ((dx * dx + dy * dy) <= r2);
                }
            }
        }
        return count;
    }
};

class SpatialHashSoA {
    float cellSize_;
    float invCellSize_;
    int gridDim_;
    std::vector<int32_t> cellStart_;
    std::vector<float> ox_, oy_;
    std::vector<int32_t> oid_;

    inline int cellIdx(float x, float y) const {
        int cx = std::clamp(static_cast<int>(x * invCellSize_), 0, gridDim_ - 1);
        int cy = std::clamp(static_cast<int>(y * invCellSize_), 0, gridDim_ - 1);
        return cy * gridDim_ + cx;
    }
public:
    SpatialHashSoA(float worldSize, float cellSize)
        : cellSize_(cellSize), invCellSize_(1.0f / cellSize),
          gridDim_(std::max(1, static_cast<int>(std::ceil(worldSize / cellSize)))) {}

    void build(const EntitiesSoA& src) {
        const size_t n = src.x.size();
        const int numCells = gridDim_ * gridDim_;
        std::vector<int32_t> counts(numCells, 0);
        for (size_t i = 0; i < n; ++i) counts[cellIdx(src.x[i], src.y[i])]++;

        cellStart_.assign(numCells + 1, 0);
        for (int c = 0; c < numCells; ++c) cellStart_[c + 1] = cellStart_[c] + counts[c];

        std::vector<int32_t> writePos = cellStart_;
        ox_.resize(n); oy_.resize(n); oid_.resize(n);
        for (size_t i = 0; i < n; ++i) {
            int c = cellIdx(src.x[i], src.y[i]);
            int32_t dst = writePos[c]++;
            ox_[dst]  = src.x[i];
            oy_[dst]  = src.y[i];
            oid_[dst] = src.id[i];
        }
    }

    int64_t query(float qx, float qy, float r, float r2) const {
        int64_t count = 0;
        int minCx = std::clamp(static_cast<int>((qx - r) * invCellSize_), 0, gridDim_ - 1);
        int maxCx = std::clamp(static_cast<int>((qx + r) * invCellSize_), 0, gridDim_ - 1);
        int minCy = std::clamp(static_cast<int>((qy - r) * invCellSize_), 0, gridDim_ - 1);
        int maxCy = std::clamp(static_cast<int>((qy + r) * invCellSize_), 0, gridDim_ - 1);
        const float* __restrict px = ox_.data();
        const float* __restrict py = oy_.data();

        for (int cy = minCy; cy <= maxCy; ++cy) {
            int rowBase = cy * gridDim_;
            for (int cx = minCx; cx <= maxCx; ++cx) {
                int c = rowBase + cx;
                int32_t s = cellStart_[c];
                int32_t e = cellStart_[c + 1];
                for (int32_t i = s; i < e; ++i) {
                    float dx = px[i] - qx;
                    float dy = py[i] - qy;
                    count += ((dx * dx + dy * dy) <= r2);
                }
            }
        }
        return count;
    }
};

// -----------------------------------------------------------------------------
// 7. Geracao de Workload (Uniforme vs. Clustered/Agrupado)
// -----------------------------------------------------------------------------
static void generateWorkload(int n, int numQueries, float worldSize,
                             const std::string& distType, uint32_t seed,
                             std::vector<EntityAoS>& ents,
                             std::vector<float>& qx, std::vector<float>& qy) {
    std::mt19937 gen(seed);
    std::uniform_real_distribution<float> uni(0.0f, worldSize);
    std::uniform_real_distribution<float> vel(-10.0f, 10.0f);

    ents.resize(n);
    qx.resize(numQueries);
    qy.resize(numQueries);

    if (distType == "uniform") {
        for (int i = 0; i < n; ++i) {
            ents[i] = {uni(gen), uni(gen), i,
                       vel(gen), vel(gen), 0.0f, 0.0f,
                       1.0f, 1.0f, 100.0f, 0.0f, 1.0f,
                       1u, static_cast<uint32_t>(i & 3), 0u, static_cast<uint32_t>(i)};
        }
        for (int i = 0; i < numQueries; ++i) {
            qx[i] = uni(gen);
            qy[i] = uni(gen);
        }
    } else if (distType == "clustered") {
        // 8 centros de aglomeracao (simulando batalhas/grupos em um mapa de jogo)
        constexpr int K = 8;
        std::uniform_real_distribution<float> centerDist(80.0f, worldSize - 80.0f);
        float cx[K], cy[K];
        for (int k = 0; k < K; ++k) { cx[k] = centerDist(gen); cy[k] = centerDist(gen); }

        std::uniform_int_distribution<int> pickCluster(0, K - 1);
        std::uniform_real_distribution<float> prob(0.0f, 1.0f);
        std::normal_distribution<float> gauss(0.0f, 18.0f);

        for (int i = 0; i < n; ++i) {
            float x, y;
            if (prob(gen) < 0.90f) {
                int c = pickCluster(gen);
                x = std::clamp(cx[c] + gauss(gen), 0.0f, worldSize);
                y = std::clamp(cy[c] + gauss(gen), 0.0f, worldSize);
            } else {
                x = uni(gen);
                y = uni(gen);
            }
            ents[i] = {x, y, i,
                       vel(gen), vel(gen), 0.0f, 0.0f,
                       1.0f, 1.0f, 100.0f, 0.0f, 1.0f,
                       1u, static_cast<uint32_t>(i & 3), 0u, static_cast<uint32_t>(i)};
        }
        // Consultas focadas nas entidades (percepcao/colisao de agentes ativos)
        std::uniform_int_distribution<int> pickEnt(0, n - 1);
        std::normal_distribution<float> jitter(0.0f, 5.0f);
        for (int i = 0; i < numQueries; ++i) {
            int idx = pickEnt(gen);
            qx[i] = std::clamp(ents[idx].x + jitter(gen), 0.0f, worldSize);
            qy[i] = std::clamp(ents[idx].y + jitter(gen), 0.0f, worldSize);
        }
    } else {
        throw std::invalid_argument("Distribuicao invalida: " + distType);
    }
}

// -----------------------------------------------------------------------------
// 8. Funcao Principal
// -----------------------------------------------------------------------------
int main(int argc, char* argv[]) {
    std::string estrutura = "spatial_hash"; // quadtree | bvh | spatial_hash | bruteforce
    std::string layout    = "soa";          // aos | soa
    std::string distType  = "uniform";      // uniform | clustered
    int densidade         = 10000;
    float raio            = 25.0f;
    float worldSize       = 1000.0f;
    float cellSize        = 25.0f;
    int numQueries        = 5000;
    int passes            = 1;              // numero de passagens sobre o lote de consultas
    int warmupQueries     = 500;
    uint32_t seed         = 42;
    std::string perfCtl;
    std::string perfAck;

    for (int i = 1; i < argc; ++i) {
        std::string a = argv[i];
        if (a == "--estrutura" && i + 1 < argc)      estrutura = argv[++i];
        else if (a == "--layout" && i + 1 < argc)    layout = argv[++i];
        else if (a == "--dist" && i + 1 < argc)      distType = argv[++i];
        else if (a == "--n" && i + 1 < argc)         densidade = std::stoi(argv[++i]);
        else if (a == "--raio" && i + 1 < argc)      raio = std::stof(argv[++i]);
        else if (a == "--cell" && i + 1 < argc)      cellSize = std::stof(argv[++i]);
        else if (a == "--queries" && i + 1 < argc)   numQueries = std::stoi(argv[++i]);
        else if (a == "--passes" && i + 1 < argc)    passes = std::stoi(argv[++i]);
        else if (a == "--warmup" && i + 1 < argc)    warmupQueries = std::stoi(argv[++i]);
        else if (a == "--seed" && i + 1 < argc)      seed = static_cast<uint32_t>(std::stoul(argv[++i]));
        else if (a == "--perf-ctl" && i + 1 < argc)  perfCtl = argv[++i];
        else if (a == "--perf-ack" && i + 1 < argc)  perfAck = argv[++i];
    }

    std::vector<EntityAoS> entsAoS;
    std::vector<float> qx, qy;
    generateWorkload(densidade, numQueries, worldSize, distType, seed, entsAoS, qx, qy);
    EntitiesSoA entsSoA = EntitiesSoA::fromAoS(entsAoS);

    const float r2 = raio * raio;
    const int wu = std::min(warmupQueries, numQueries);

    PerfController perf(perfCtl, perfAck);

    double buildUs = 0.0;
    double queryTotalUs = 0.0;
    int64_t totalMatches = 0;
    volatile int64_t warmupSink = 0;

    auto runBench = [&](auto& structure, const auto& input, auto queryFn) {
        // 1. Medicao isolada de construcao (build)
        auto t0 = std::chrono::steady_clock::now();
        structure.build(input);
        auto t1 = std::chrono::steady_clock::now();
        buildUs = std::chrono::duration<double, std::micro>(t1 - t0).count();

        // 2. Warm-up (descartado da medicao e fora do perf)
        int64_t wMatches = 0;
        for (int i = 0; i < wu; ++i) {
            wMatches += queryFn(structure, qx[i], qy[i]);
        }
        warmupSink = wMatches;

        // 3. Medicao isolada das consultas (com perf stat ativado apenas aqui!)
        perf.enable();
        auto q0 = std::chrono::steady_clock::now();
        int64_t matches = 0;
        for (int p = 0; p < passes; ++p) {
            for (int i = 0; i < numQueries; ++i) {
                matches += queryFn(structure, qx[i], qy[i]);
            }
        }
        auto q1 = std::chrono::steady_clock::now();
        perf.disable();

        queryTotalUs = std::chrono::duration<double, std::micro>(q1 - q0).count();
        totalMatches = matches;
    };

    if (estrutura == "quadtree" && layout == "aos") {
        QuadTreeAoS qt(worldSize);
        runBench(qt, entsAoS, [r2](const QuadTreeAoS& s, float x, float y) { return s.query(x, y, r2); });
    } else if (estrutura == "quadtree" && layout == "soa") {
        QuadTreeSoA qt(worldSize);
        runBench(qt, entsSoA, [r2](const QuadTreeSoA& s, float x, float y) { return s.query(x, y, r2); });
    } else if (estrutura == "bvh" && layout == "aos") {
        BVHAoS bvh;
        runBench(bvh, entsAoS, [r2](const BVHAoS& s, float x, float y) { return s.query(x, y, r2); });
    } else if (estrutura == "bvh" && layout == "soa") {
        BVHSoA bvh;
        runBench(bvh, entsSoA, [r2](const BVHSoA& s, float x, float y) { return s.query(x, y, r2); });
    } else if (estrutura == "spatial_hash" && layout == "aos") {
        SpatialHashAoS sh(worldSize, cellSize);
        runBench(sh, entsAoS, [raio, r2](const SpatialHashAoS& s, float x, float y) { return s.query(x, y, raio, r2); });
    } else if (estrutura == "spatial_hash" && layout == "soa") {
        SpatialHashSoA sh(worldSize, cellSize);
        runBench(sh, entsSoA, [raio, r2](const SpatialHashSoA& s, float x, float y) { return s.query(x, y, raio, r2); });
    } else if (estrutura == "bruteforce" && layout == "aos") {
        BruteForceAoS bf;
        runBench(bf, entsAoS, [r2](const BruteForceAoS& s, float x, float y) { return s.query(x, y, r2); });
    } else if (estrutura == "bruteforce" && layout == "soa") {
        BruteForceSoA bf;
        runBench(bf, entsSoA, [r2](const BruteForceSoA& s, float x, float y) { return s.query(x, y, r2); });
    } else {
        std::cerr << "Combinacao invalida: estrutura=" << estrutura << " layout=" << layout << "\n";
        return 1;
    }

    (void)warmupSink;
    const int64_t totalQueriesExecuted = static_cast<int64_t>(numQueries) * passes;
    const double queryLatUs = queryTotalUs / static_cast<double>(totalQueriesExecuted);

    // Saida CSV limpa: build_us,query_total_us,query_lat_us,total_queries,matches
    std::cout << std::fixed << std::setprecision(6)
              << buildUs << ","
              << queryTotalUs << ","
              << queryLatUs << ","
              << totalQueriesExecuted << ","
              << totalMatches << "\n";
    return 0;
}
