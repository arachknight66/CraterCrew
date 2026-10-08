class_name LanDiscovery
extends Node

const DISCOVERY_PORT := 24571
const PROTOCOL := 2
const MAGIC := "arc-tanks-lan"
const HOST_TTL_MS := 3500

var _host_socket: PacketPeerUDP
var _scan_socket: PacketPeerUDP
var _host_info: Dictionary = {}
var _hosts: Dictionary = {}
var _next_query_ms := 0


func start_host(host_name: String, game_port: int) -> void:
	stop_host()
	_host_socket = PacketPeerUDP.new()
	if _host_socket.bind(DISCOVERY_PORT, "0.0.0.0") != OK:
		_host_socket = null
		return
	_host_info = {"magic": MAGIC, "protocol": PROTOCOL, "port": game_port,
		"host_id": Crypto.new().generate_random_bytes(12).hex_encode(),
		"name": host_name.left(32), "count": 1, "status": "lobby"}


func stop_host() -> void:
	if _host_socket != null:
		_host_socket.close()
	_host_socket = null
	_host_info.clear()


func update_host(count: int, status: String) -> void:
	_host_info["count"] = count
	_host_info["status"] = status


func start_scan() -> void:
	stop_scan()
	_scan_socket = PacketPeerUDP.new()
	if _scan_socket.bind(0, "0.0.0.0") != OK:
		_scan_socket = null
		return
	_scan_socket.set_broadcast_enabled(true)
	_next_query_ms = 0


func stop_scan() -> void:
	if _scan_socket != null:
		_scan_socket.close()
	_scan_socket = null
	_hosts.clear()


func get_hosts() -> Array:
	var result: Array = []
	var now := Time.get_ticks_msec()
	for key in _hosts.keys():
		if now - int(_hosts[key]["seen"]) > HOST_TTL_MS:
			_hosts.erase(key)
		else:
			var entry: Dictionary = _hosts[key].duplicate()
			entry.erase("seen")
			result.append(entry)
	return result


func _process(_delta: float) -> void:
	if _host_socket != null:
		for _i in range(mini(_host_socket.get_available_packet_count(), 32)):
			var packet := _host_socket.get_packet()
			var address := _host_socket.get_packet_ip()
			var port := _host_socket.get_packet_port()
			if packet.size() > 256:
				continue
			var query = JSON.parse_string(packet.get_string_from_utf8())
			if query is Dictionary and query.get("magic") == MAGIC and query.get("protocol") == PROTOCOL:
				_host_socket.set_dest_address(address, port)
				_host_socket.put_packet(JSON.stringify(_host_info).to_utf8_buffer())
	if _scan_socket == null:
		return
	var now := Time.get_ticks_msec()
	if now >= _next_query_ms:
		_next_query_ms = now + 1000
		var query := JSON.stringify({"magic": MAGIC, "protocol": PROTOCOL}).to_utf8_buffer()
		for address in ["255.255.255.255", "127.0.0.1"]:
			_scan_socket.set_dest_address(address, DISCOVERY_PORT)
			_scan_socket.put_packet(query)
	for _i in range(mini(_scan_socket.get_available_packet_count(), 32)):
		var packet := _scan_socket.get_packet()
		var address := _scan_socket.get_packet_ip()
		if packet.size() > 1024:
			continue
		var info = JSON.parse_string(packet.get_string_from_utf8())
		if not info is Dictionary or info.get("magic") != MAGIC or info.get("protocol") != PROTOCOL:
			continue
		var port := int(info.get("port", 0))
		if port < 1024 or port > 65535:
			continue
		var key := str(info.get("host_id", address + ":" + str(port))).left(64)
		if _hosts.has(key) and address.begins_with("127.") and not str(_hosts[key].address).begins_with("127."):
			address = str(_hosts[key].address)
		_hosts[key] = {"address": address, "port": port,
			"name": str(info.get("name", "LAN game")).left(32),
			"count": clampi(int(info.get("count", 0)), 0, 4),
			"status": str(info.get("status", "lobby")).left(24), "seen": now}


func _exit_tree() -> void:
	stop_host()
	stop_scan()
