import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Industrial IoT Viewer',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0052CC), // Industrial Blue
          brightness: Brightness.light,
        ),
        textTheme: GoogleFonts.interTextTheme(),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0052CC),
          brightness: Brightness.dark,
        ),
        textTheme: GoogleFonts.interTextTheme(ThemeData.dark().textTheme),
      ),
      themeMode: ThemeMode.system,
      home: const BleScanPage(),
    );
  }
}

// --- Models ---

class CommonPayload {
  final String deviceId;
  final String deviceName;
  final int timestamp;
  final List<DataGroup> dataGroups;

  CommonPayload({
    required this.deviceId,
    required this.deviceName,
    required this.timestamp,
    required this.dataGroups,
  });

  factory CommonPayload.fromJson(Map<String, dynamic> json) {
    return CommonPayload(
      deviceId: json['device_id'] ?? '',
      deviceName: json['device_name'] ?? 'Unknown Device',
      timestamp: json['timestamp'] ?? 0,
      dataGroups: (json['data_groups'] as List<dynamic>?)
              ?.map((e) => DataGroup.fromJson(e))
              .toList() ??
          [],
    );
  }
}

class DataGroup {
  final String category;
  final List<DataItem> items;

  DataGroup({required this.category, required this.items});

  factory DataGroup.fromJson(Map<String, dynamic> json) {
    return DataGroup(
      category: json['category'] ?? 'General',
      items: (json['items'] as List<dynamic>?)
              ?.map((e) => DataItem.fromJson(e))
              .toList() ??
          [],
    );
  }
}

class DataItem {
  final String name;
  final dynamic value;
  final String unit;

  DataItem({required this.name, required this.value, required this.unit});

  factory DataItem.fromJson(Map<String, dynamic> json) {
    return DataItem(
      name: json['name'] ?? '',
      value: json['value'],
      unit: json['unit'] ?? '',
    );
  }
}

// --- Pages ---

class BleScanPage extends StatefulWidget {
  const BleScanPage({super.key});

  @override
  State<BleScanPage> createState() => _BleScanPageState();
}

class _BleScanPageState extends State<BleScanPage> {
  // Use a simple list for demo. Real app might filter by specific service UUIDs.
  List<ScanResult> _scanResults = [];
  bool _isScanning = false;
  late StreamSubscription<List<ScanResult>> _scanSubscription;
  late StreamSubscription<bool> _isScanningSubscription;

  @override
  void initState() {
    super.initState();
    _scanSubscription = FlutterBluePlus.scanResults.listen((results) {
      if (mounted) {
        setState(() {
          _scanResults = results;
        });
      }
    });

    _isScanningSubscription = FlutterBluePlus.isScanning.listen((state) {
      if (mounted) {
        setState(() {
          _isScanning = state;
        });
      }
    });
  }

  @override
  void dispose() {
    _scanSubscription.cancel();
    _isScanningSubscription.cancel();
    super.dispose();
  }

  Future<void> onScanPressed() async {
    try {
      // In a real scenario, you'd verify permissions here first.
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 15));
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Scan Error: $e')),
      );
    }
  }

  Future<void> onStopPressed() async {
    try {
      FlutterBluePlus.stopScan();
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Stop Error: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Device Scanner'),
        actions: [
          if (_isScanning)
            IconButton(
              icon: const Icon(Icons.stop),
              onPressed: onStopPressed,
            )
          else
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: onScanPressed,
            ),
        ],
      ),
      body: _scanResults.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                   const Icon(Icons.bluetooth_searching, size: 64, color: Colors.grey),
                   const SizedBox(height: 16),
                   Text(
                    'No devices found.\nTap refresh to scan.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 32),
                  // For Simulator/Demo purposes, a manual entry button
                  ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (context) => const DataViewPage(deviceID: "BEACON_001"),
                        ),
                      );
                    },
                    child: const Text("Open Demo Device (BEACON_001)"),
                  )
                ],
              ),
            )
          : ListView.separated(
              itemCount: _scanResults.length,
              separatorBuilder: (c, i) => const Divider(),
              itemBuilder: (context, index) {
                final result = _scanResults[index];
                final name = result.device.platformName.isNotEmpty
                    ? result.device.platformName
                    : 'Unknown Device';
                final id = result.device.remoteId.str;
                
                return ListTile(
                  title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(id),
                  trailing: Text('${result.rssi} dBm'),
                  onTap: () {
                    // In a real app, you might map the MAC/UUID to the MQTT ID.
                    // Here we assume the device's advertised name or ID maps to the server ID.
                    // For this demo, we'll pass the Name if available, else ID.
                    // Assuming BEACON_001 is mapped.
                    String targetID = name.replaceAll(' ', '_'); 
                    if (targetID.isEmpty) targetID = id;
                    
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (context) => DataViewPage(deviceID: targetID),
                      ),
                    );
                  },
                );
              },
            ),
    );
  }
}

// --- Data Viewer ---

class DataViewPage extends StatefulWidget {
  final String deviceID;
  const DataViewPage({super.key, required this.deviceID});

  @override
  State<DataViewPage> createState() => _DataViewPageState();
}

class _DataViewPageState extends State<DataViewPage> {
  MqttServerClient? client;
  CommonPayload? _latestPayload;
  bool _isConnected = false;
  String _statusText = 'Connecting...';

  @override
  void initState() {
    super.initState();
    _connectMQTT();
  }

  Future<void> _connectMQTT() async {
    // Generate a unique client ID
    final clientId = 'flutter_client_${DateTime.now().millisecondsSinceEpoch}';
    client = MqttServerClient('broker.emqx.io', clientId);
    client!.port = 1883;
    client!.logging(on: false);
    client!.keepAlivePeriod = 20;
    client!.onDisconnected = onDisconnected;
    client!.onConnected = onConnected;

    final connMess = MqttConnectMessage()
        .withClientIdentifier(clientId)
        .startClean() // Non persistent session for view only
        .withWillQos(MqttQos.atLeastOnce);
    client!.connectionMessage = connMess;

    try {
      await client!.connect();
    } on NoConnectionException catch (e) {
      setState(() => _statusText = 'Connection failed: $e');
      client!.disconnect();
    } on SocketException catch (e) {
      setState(() => _statusText = 'Socket error: $e');
      client!.disconnect();
    }
  }

  void onConnected() {
    setState(() {
      _isConnected = true;
      _statusText = 'Connected';
    });
    
    // Subscribe to app/view/{deviceID}
    final topic = 'app/view/${widget.deviceID}';
    client!.subscribe(topic, MqttQos.atMostOnce);
    
    // Listen
    client!.updates!.listen((List<MqttReceivedMessage<MqttMessage?>>? c) {
      final MqttPublishMessage recMess = c![0].payload as MqttPublishMessage;
      final pt =
          MqttPublishPayload.bytesToStringAsString(recMess.payload.message);
      
      try {
        final jsonMap = jsonDecode(pt);
        final payload = CommonPayload.fromJson(jsonMap);
        if (mounted) {
          setState(() {
            _latestPayload = payload;
          });
        }
      } catch (e) {
        print("Error parsing JSON: $e");
      }
    });

    print('Subscribed to $topic');

    // 2. Send Start Command
    _publishControl("start");
  }

  void _publishControl(String command) {
    if (client == null || client!.connectionStatus!.state != MqttConnectionState.connected) return;
    
    final topic = 'app/control/${widget.deviceID}';
    final builder = MqttClientPayloadBuilder();
    builder.addString('{"command": "$command"}');
    
    client!.publishMessage(topic, MqttQos.atLeastOnce, builder.payload!);
    print('Sent $command to $topic');
  }

  void onDisconnected() {
    if (mounted) {
      setState(() {
        _isConnected = false;
        _statusText = 'Disconnected';
      });
    }
  }

  @override
  void dispose() {
    _publishControl("stop");
    client?.disconnect();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.deviceID),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(20),
          child: Container(
            color: _isConnected ? Colors.green : Colors.red,
            height: 20,
            width: double.infinity,
            alignment: Alignment.center,
            child: Text(
              _statusText,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        ),
      ),
      body: _latestPayload == null
          ? const Center(child: Text("Waiting for data..."))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                 _buildHeader(),
                 const SizedBox(height: 16),
                 ..._latestPayload!.dataGroups.map((g) => _buildGroupCard(g)),
              ],
            ),
    );
  }

  Widget _buildHeader() {
    final date = DateTime.fromMillisecondsSinceEpoch(
            (_latestPayload?.timestamp ?? 0) * 1000) // Go sends Unix seconds usually, or millis? 
            // My Go code sent Unix() which is seconds. Sparkplug dummy sent Milli. 
            // Let's assume user standardized it in Go. 
            // Go code line: Timestamp: time.Now().Unix() (Seconds)
            // Sparkplug parser line: Timestamp: int64(payload.GetTimestamp()) (Milli for Sparkplug usually)
            // I should handle normalization in Go more carefully. 
            // For now, I will guess based on magnitude or just assume Millis if > 10^11.
            ;
    
    // Simple verification: 2024 is ~1.7e9 (Seconds). 1.7e12 (Millis).
    int ts = _latestPayload!.timestamp;
    DateTime dt = (ts > 100000000000) 
        ? DateTime.fromMillisecondsSinceEpoch(ts) 
        : DateTime.fromMillisecondsSinceEpoch(ts * 1000);
        
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _latestPayload!.deviceName,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(
              "Last Update: ${DateFormat('yyyy-MM-dd HH:mm:ss').format(dt)}",
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupCard(DataGroup group) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              group.category,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const Divider(),
            ...group.items.map((item) => _buildItemRow(item)),
          ],
        ),
      ),
    );
  }

  Widget _buildItemRow(DataItem item) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            item.name,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          ),
          Row(
            children: [
              Text(
                "${item.value}",
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (item.unit.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    item.unit,
                    style: TextStyle(
                      fontSize: 14,
                      color: Colors.grey[600],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
