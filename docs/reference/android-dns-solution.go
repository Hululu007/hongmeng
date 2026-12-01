// Package dns 提供自定义 DNS 解析支持。
//
// 解决 Android 真机上 /etc/resolv.conf 不存在导致纯 Go DNS 解析器失败的问题。
//
// 策略：用内置静态 DNS 服务器 IP 直连查询，不依赖系统配置。
package dns

import (
	"context"
	"crypto/tls"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/exec"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

// defaultDNS 是内置静态 DNS 服务器列表（IP 直连，无需递归解析）。
var defaultDNS = []string{
	"223.5.5.5:53",    // 阿里 DNS
	"119.29.29.29:53", // 腾讯 DNS
	"114.114.114.114:53",
	"8.8.8.8:53", // Google DNS
	"1.1.1.1:53", // Cloudflare DNS
}

// ipCache 缓存已解析的 IP，避免重复查询。
// 使用 sync.RWMutex 保护并发读写安全。
var (
	ipCache   = make(map[string]ipCacheEntry)
	ipCacheMu sync.RWMutex
)

type ipCacheEntry struct {
	ip       string
	expireAt time.Time
}

// Setup 初始化自定义 DNS 解析器并接管 Go 默认解析器。
//
// 关键修复：
//  1. 真正把带 PreferGo=true 的自定义 net.Resolver 写回 net.DefaultResolver，
//     使所有走标准库 DNS 的代码（含 auth 包的 http.Client）都使用自定义解析。
//  2. 安卓真机上交叉编译产物运行时 runtime.GOOS 仍为 "linux"，
//     因此不再依赖 runtime.GOOS=="android" 判断，而是直接探测 Android DNS。
//
// 返回值同时可供调用方显式注入到 http.Transport.DialContext 等位置。
func Setup() *net.Resolver {
	servers := collectDNSServers()
	fmt.Fprintf(os.Stderr, "[DNS] servers: %v\n", servers)

	r := &net.Resolver{
		// 强制使用纯 Go 解析器，避免安卓上 cgo/libresolv 依赖不存在的 resolv.conf。
		PreferGo: true,
		// 自定义拨号：先尝试直连 DNS 服务器，最后回退系统解析器。
		Dial: resolverDialer(servers),
	}

	// 接管全局默认解析器，让 net.LookupHost / http 等标准库调用都生效。
	net.DefaultResolver = r
	return r
}

// resolverDialer 返回一个 net.Resolver.Dial 函数。
// 它先尝试用内置/收集的 DNS 服务器直接查询（IP 直连，无递归依赖），
// 失败后再回退到系统默认解析器（带超时），避免安卓无 resolv.conf 时解析失败。
func resolverDialer(servers []string) func(ctx context.Context, network, addr string) (net.Conn, error) {
	return func(ctx context.Context, network, addr string) (net.Conn, error) {
		host, port, err := net.SplitHostPort(addr)
		if err != nil {
			// 非 host:port 形式，交给系统默认拨号。
			d := net.Dialer{Timeout: 5 * time.Second}
			return d.DialContext(ctx, network, addr)
		}

		// 已经是 IP，直接拨号。
		if net.ParseIP(host) != nil {
			d := net.Dialer{Timeout: 5 * time.Second}
			return d.DialContext(ctx, network, addr)
		}

		// 用收集到的 DNS 服务器直连查询（UDP → TCP）。
		if ip := directDNSResolve(ctx, host); ip != "" {
			target := net.JoinHostPort(ip, port)
			d := net.Dialer{Timeout: 5 * time.Second}
			return d.DialContext(ctx, network, target)
		}

		// 最后回退到系统默认解析器（带 2 秒超时）。
		if ip := trySystemResolve(ctx, host); ip != "" {
			target := net.JoinHostPort(ip, port)
			d := net.Dialer{Timeout: 5 * time.Second}
			return d.DialContext(ctx, network, target)
		}

		fmt.Fprintf(os.Stderr, "[DNS] FAILED to resolve %s via resolverDialer\n", host)
		// 兜底：直接交给系统默认拨号，让 Go 自行处理（可能失败但保留最后机会）。
		d := net.Dialer{Timeout: 5 * time.Second}
		return d.DialContext(ctx, network, addr)
	}
}

// DialContext 是自定义的拨号函数，替代 net.Dialer.DialContext。
// 注入到 http.Transport.DialContext，在拨号前先解析域名。
func DialContext(ctx context.Context, network, addr string) (net.Conn, error) {
	host, port, err := net.SplitHostPort(addr)
	if err != nil {
		d := net.Dialer{Timeout: 10 * time.Second}
		return d.DialContext(ctx, network, addr)
	}

	// 已经是 IP，直接拨号
	if net.ParseIP(host) != nil {
		d := net.Dialer{Timeout: 10 * time.Second}
		return d.DialContext(ctx, network, addr)
	}

	// 解析域名
	ip := resolveHost(ctx, host)
	if ip == "" {
		// 所有 DNS 方法失败，最后尝试直接拨号让系统处理
		d := net.Dialer{Timeout: 10 * time.Second}
		return d.DialContext(ctx, network, addr)
	}

	target := net.JoinHostPort(ip, port)
	d := net.Dialer{Timeout: 10 * time.Second}
	return d.DialContext(ctx, network, target)
}

// resolveHost 解析主机名为 IP。
// 顺序：缓存 → 直连 DNS（UDP→TCP）→ 系统 DNS（带超时）
func resolveHost(ctx context.Context, host string) string {
	ipCacheMu.RLock()
	entry, ok := ipCache[host]
	ipCacheMu.RUnlock()
	if ok && time.Now().Before(entry.expireAt) {
		return entry.ip
	}

	// 1. 直连 DNS 服务器查询（IP 直连，无递归依赖）
	if ip := directDNSResolve(ctx, host); ip != "" {
		cacheIP(host, ip)
		return ip
	}

	// 2. 系统默认解析器（带 2 秒超时）
	if ip := trySystemResolve(ctx, host); ip != "" {
		cacheIP(host, ip)
		return ip
	}

	fmt.Fprintf(os.Stderr, "[DNS] FAILED to resolve %s\n", host)
	return ""
}

// trySystemResolve 尝试使用系统默认解析器（带 2 秒超时）。
func trySystemResolve(ctx context.Context, host string) string {
	resolveCtx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	r := net.DefaultResolver
	ips, err := r.LookupHost(resolveCtx, host)
	if err != nil || len(ips) == 0 {
		return ""
	}
	return ips[0]
}

// directDNSResolve 直接连 DNS 服务器查询（UDP → TCP）。
func directDNSResolve(ctx context.Context, hostname string) string {
	servers := collectDNSServers()
	for _, srv := range servers {
		select {
		case <-ctx.Done():
			return ""
		default:
		}
		if ip := dnsQuery(ctx, srv, hostname, "udp"); ip != "" {
			return ip
		}
		if ip := dnsQuery(ctx, srv, hostname, "tcp"); ip != "" {
			return ip
		}
	}
	return ""
}

// dnsQuery 向单个 DNS 服务器发送查询并解析 A 记录。
func dnsQuery(ctx context.Context, server, hostname, transport string) string {
	msg := buildDNSQuery(hostname)

	var conn net.Conn
	var err error
	d := net.Dialer{Timeout: 3 * time.Second}

	if transport == "tcp" {
		conn, err = d.DialContext(ctx, "tcp", server)
	} else {
		conn, err = d.DialContext(ctx, "udp", server)
	}
	if err != nil {
		return ""
	}
	defer conn.Close()
	conn.SetDeadline(time.Now().Add(3 * time.Second))

	if transport == "tcp" {
		lenBuf := []byte{byte(len(msg) >> 8), byte(len(msg))}
		if _, err := conn.Write(append(lenBuf, msg...)); err != nil {
			return ""
		}
	} else {
		if _, err := conn.Write(msg); err != nil {
			return ""
		}
	}

	buf := make([]byte, 1024)
	n, err := conn.Read(buf)
	if err != nil || n < 12 {
		return ""
	}

	resp := buf
	if transport == "tcp" {
		resp = buf[2:]
		n -= 2
	}
	if n < 12 {
		return ""
	}
	return parseDNSResponse(resp, n, 12, hostname)
}

// buildDNSQuery 构建 DNS 查询消息。
func buildDNSQuery(hostname string) []byte {
	var buf []byte
	buf = append(buf, 0xAB, 0xCD) // Transaction ID
	buf = append(buf, 0x01, 0x00) // Flags: standard query, recursion desired
	buf = append(buf, 0x00, 0x01) // Questions: 1
	buf = append(buf, 0x00, 0x00) // Answer RRs: 0
	buf = append(buf, 0x00, 0x00) // Authority RRs: 0
	buf = append(buf, 0x00, 0x00) // Additional RRs: 0

	parts := strings.Split(strings.TrimSuffix(hostname, "."), ".")
	for _, part := range parts {
		if len(part) > 63 {
			part = part[:63]
		}
		buf = append(buf, byte(len(part)))
		buf = append(buf, []byte(part)...)
	}
	buf = append(buf, 0x00)       // 结束标记
	buf = append(buf, 0x00, 0x01) // QTYPE: A
	buf = append(buf, 0x00, 0x01) // QCLASS: IN
	return buf
}

// parseDNSResponse 解析 DNS 响应，提取 A 记录 IP。
func parseDNSResponse(buf []byte, n, offset int, hostname string) string {
	if n < 12 {
		return ""
	}
	rcode := buf[3] & 0x0F
	if rcode != 0 {
		return ""
	}
	qdcount := int(buf[4])<<8 | int(buf[5])
	ancount := int(buf[6])<<8 | int(buf[7])
	pos := offset

	for i := 0; i < qdcount; i++ {
		pos = skipName(buf, pos, n)
		if pos < 0 || pos+4 > n {
			return ""
		}
		pos += 4
	}

	for i := 0; i < ancount; i++ {
		pos = skipName(buf, pos, n)
		if pos < 0 || pos+10 > n {
			return ""
		}
		rrType := int(buf[pos])<<8 | int(buf[pos+1])
		rdLength := int(buf[pos+8])<<8 | int(buf[pos+9])
		pos += 10
		if pos+rdLength > n {
			return ""
		}
		if rrType == 1 && rdLength == 4 {
			return net.IPv4(buf[pos], buf[pos+1], buf[pos+2], buf[pos+3]).String()
		}
		pos += rdLength
	}
	return ""
}

// skipName 跳过 DNS 名称字段（含指针压缩）。
func skipName(buf []byte, pos, n int) int {
	for pos < n {
		b := buf[pos]
		if b == 0 {
			return pos + 1
		}
		if b&0xC0 == 0xC0 {
			return pos + 2
		}
		pos += int(b) + 1
	}
	return -1
}

// cacheIP 缓存域名到 IP 的映射，有效期 5 分钟。
// 使用写锁保护并发安全。
func cacheIP(host, ip string) {
	ipCacheMu.Lock()
	ipCache[host] = ipCacheEntry{ip: ip, expireAt: time.Now().Add(5 * time.Minute)}
	ipCacheMu.Unlock()
}

// ---- DNS 服务器收集 ----

// collectDNSServers 按优先级收集 DNS 服务器地址。
func collectDNSServers() []string {
	var servers []string
	seen := make(map[string]bool)

	add := func(s string) {
		s = strings.TrimSpace(s)
		if s == "" || seen[s] {
			return
		}
		seen[s] = true
		servers = append(servers, s)
	}

	// 1. 环境变量 CNB2API_DNS（支持逗号或空格分隔）
	if envDNS := os.Getenv("CNB2API_DNS"); envDNS != "" {
		for _, s := range parseDNSServers(envDNS) {
			add(s)
		}
		if len(servers) > 0 {
			return servers
		}
	}

	// 2. /etc/resolv.conf
	for _, s := range readResolvConf() {
		add(s)
	}

	// 3. Android 系统属性（直接探测，不依赖 runtime.GOOS）。
	//
	// 注意：交叉编译 GOOS=android 的产物在真机上运行时，runtime.GOOS 仍是
	// "linux"（GOOS 仅影响编译目标），所以不能用 runtime.GOOS=="android" 判断。
	// 这里改为：没有有效 resolv.conf 时直接尝试 Android getprop 探测，
	// 无论宿主是什么系统，能拿到就用。
	if !hasValidResolvConf() {
		for _, s := range readAndroidDNS() {
			add(s)
		}
	}

	// 4. 内置静态 DNS
	for _, s := range defaultDNS {
		add(s)
	}

	return servers
}

func readResolvConf() []string {
	data, err := os.ReadFile("/etc/resolv.conf")
	if err != nil {
		return nil
	}
	return parseResolvConf(string(data))
}

func parseResolvConf(content string) []string {
	var servers []string
	nsRe := regexp.MustCompile(`(?m)^\s*nameserver\s+(\S+)`)
	for _, m := range nsRe.FindAllStringSubmatch(content, -1) {
		ip := strings.TrimSpace(m[1])
		if ip != "" {
			servers = append(servers, ip+":53")
		}
	}
	return servers
}

func hasValidResolvConf() bool {
	data, err := os.ReadFile("/etc/resolv.conf")
	if err != nil {
		return false
	}
	return strings.Contains(string(data), "nameserver")
}

func readAndroidDNS() []string {
	var servers []string
	props := []string{"net.dns1", "net.dns2", "net.dns3", "net.dns4", "dns.net.dns1", "dns.net.dns2"}
	for _, prop := range props {
		out, err := exec.Command("getprop", prop).Output()
		if err != nil {
			continue
		}
		ip := strings.Trim(strings.TrimSpace(string(out)), "[]\n\r\t ")
		if ip != "" && net.ParseIP(ip) != nil {
			servers = append(servers, ip+":53")
		}
	}
	if len(servers) == 0 {
		if gw := readGatewayFromProc(); gw != "" {
			servers = append(servers, gw+":53")
		}
	}
	return servers
}

func readGatewayFromProc() string {
	data, err := os.ReadFile("/proc/net/route")
	if err != nil {
		return ""
	}
	lines := strings.Split(string(data), "\n")
	for _, line := range lines[1:] {
		fields := strings.Fields(line)
		if len(fields) < 3 || fields[1] != "00000000" {
			continue
		}
		gwHex := fields[2]
		if len(gwHex) != 8 {
			continue
		}
		b := make([]byte, 4)
		for i := 0; i < 4; i++ {
			val, err := strconv.ParseUint(gwHex[i*2:i*2+2], 16, 8)
			if err != nil {
				break
			}
			b[3-i] = byte(val)
		}
		ip := net.IPv4(b[0], b[1], b[2], b[3]).String()
		if ip != "0.0.0.0" {
			return ip
		}
	}
	return ""
}

func parseDNSServers(s string) []string {
	// 支持逗号或空白（空格/制表/换行）分隔。
	fields := strings.FieldsFunc(s, func(r rune) bool {
		return r == ',' || r == ' ' || r == '\t' || r == '\n' || r == '\r'
	})
	var out []string
	for _, p := range fields {
		p = strings.TrimSpace(p)
		if p == "" {
			continue
		}
		if !strings.Contains(p, ":") {
			p = p + ":53"
		}
		out = append(out, p)
	}
	return out
}

// Port 从地址中提取端口号
func Port(addr string) int {
	_, portStr, err := net.SplitHostPort(addr)
	if err != nil {
		return 0
	}
	port, _ := strconv.Atoi(portStr)
	return port
}

// ---- 统一的 HTTP 客户端包装层 ----

// ClientOption 调整 NewHTTPClient 构造出的 http.Client 行为。
// 引入该选项机制是为了在“统一 DNS 拨号”的前提下，仍保留各上游链路
// 必要的差异化配置（如连接池大小、是否带独立 cookie jar），避免调用点
// 再各自手写重复的 http.Transport 而漏掉 DialContext 注入。
type ClientOption func(*http.Transport)

// WithMaxIdleConns 设置连接池上限（含每主机上限）。
func WithMaxIdleConns(n int) ClientOption {
	return func(t *http.Transport) {
		if n > 0 {
			t.MaxIdleConns = n
			t.MaxIdleConnsPerHost = n
		}
	}
}

// WithTLSHandshakeTimeout 设置 TLS 握手超时。
func WithTLSHandshakeTimeout(d time.Duration) ClientOption {
	return func(t *http.Transport) {
		if d > 0 {
			t.TLSHandshakeTimeout = d
		}
	}
}

// WithIdleConnPool 分别设置连接池总上限与每主机上限。
// 与 WithMaxIdleConns（两者取同一个值）互斥，优先使用更精确的本选项。
func WithIdleConnPool(total, perHost int) ClientOption {
	return func(t *http.Transport) {
		if total > 0 {
			t.MaxIdleConns = total
		}
		if perHost > 0 {
			t.MaxIdleConnsPerHost = perHost
		}
	}
}

// WithIdleConnTimeout 设置空闲连接保活时长。
func WithIdleConnTimeout(d time.Duration) ClientOption {
	return func(t *http.Transport) {
		if d > 0 {
			t.IdleConnTimeout = d
		}
	}
}

// WithResponseHeaderTimeout 设置等待响应头的超时。
func WithResponseHeaderTimeout(d time.Duration) ClientOption {
	return func(t *http.Transport) { t.ResponseHeaderTimeout = d }
}

// WithHTTP1Only 强制使用 HTTP/1.1。
// 部分上游网关对 HTTP/2 支持不佳，会出现 stream INTERNAL_ERROR，
// 因此需要在保留 DNS 注入的前提下关闭 HTTP/2。
func WithHTTP1Only() ClientOption {
	return func(t *http.Transport) {
		t.ForceAttemptHTTP2 = false
		t.TLSNextProto = map[string]func(string, *tls.Conn) http.RoundTripper{}
	}
}

// NewTransport 返回一个注入自定义 DNS 拨号的 *http.Transport。
//
// 用于 NewHTTPClient 无法满足的场景：
//   - 流式请求需要 Client.Timeout==0（长连接不能被整体超时掐断），但仍要共享带 DNS 的 Transport；
//   - 多个 http.Client 需要共享同一个连接池（如 upstream 的 HTTP 与 BillingHTTP）；
//   - 需要强制 HTTP/1.1 等特殊的 Transport 级配置。
//
// timeout 仅作为 ResponseHeaderTimeout；传 <=0 表示不限制（长连接流式场景）。
func NewTransport(timeout time.Duration, opts ...ClientOption) *http.Transport {
	t := &http.Transport{
		DialContext:         DialContext,
		ForceAttemptHTTP2:   true,
		MaxIdleConns:        16,
		MaxIdleConnsPerHost: 8,
		IdleConnTimeout:     90 * time.Second,
		TLSHandshakeTimeout: 15 * time.Second,
	}
	if timeout > 0 {
		t.ResponseHeaderTimeout = timeout
	}
	for _, opt := range opts {
		opt(t)
	}
	return t
}

// NewHTTPClient 返回一个注入自定义 DNS 拨号（dns.DialContext）的 *http.Client。
//
// 这是全仓统一的“带 DNS 的 HTTP 客户端”构造入口：所有上游链路（auth 凭证池、
// starnest、upstream）都应复用本函数，而不是各自手写 http.Transport —— 否则容易
// 像之前 upstream 那样漏掉 DialContext 注入，导致安卓无 resolv.conf 时解析失败。
//
// timeout 同时作为客户端整体超时与 ResponseHeaderTimeout；opts 可微调连接池等参数。
// 若调用方需要 Client.Timeout==0 或共享 Transport，请改用 NewTransport。
func NewHTTPClient(timeout time.Duration, opts ...ClientOption) *http.Client {
	if timeout <= 0 {
		timeout = 30 * time.Second
	}
	return &http.Client{
		Timeout:   timeout,
		Transport: NewTransport(timeout, opts...),
	}
}
