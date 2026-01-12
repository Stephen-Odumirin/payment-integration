import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'moniepoint_service.dart';

void main() {
  runApp(OrdaPosApp());
}

class OrdaPosApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OrdaPOS Terminal',
      theme: ThemeData(primarySwatch: Colors.blue, useMaterial3: true),
      home: PaymentScreen(),
    );
  }
}

class PaymentScreen extends StatefulWidget {
  @override
  _PaymentScreenState createState() => _PaymentScreenState();
}

class _PaymentScreenState extends State<PaymentScreen> {
  final MoniepointService _service = MoniepointService();
  bool _isDeviceSupported = false; // Add this flag
  
  // State variables
  List<String> _ports = [];
  String? _selectedPort;
  String _statusMessage = "Ready";
  bool _isLoading = false;
  final TextEditingController _amountController = TextEditingController();
  
  // Simple in-memory history (You will replace this with Drift later)
  List<Map<String, dynamic>> _history = [];

  @override
  void initState() {
    super.initState();
    _isDeviceSupported = _service.isSupported; 
    
    if (_isDeviceSupported) {
      _refreshPorts();
    } else {
      setState(() {
        _statusMessage = "Serial POS not supported on this device.";
      });
    }
    _refreshPorts();
  }

  Future<void> _refreshPorts() async {
    setState(() {
      _ports = _service.getAvailablePorts();
      // If we only have 1 port, select it automatically
      if (_ports.length == 1) _selectedPort = _ports.first;
    });
  }

  void _handlePayment() async {
    if (_selectedPort == null) {
      _showSnack("Please select a COM port first.");
      return;
    }
    if (_amountController.text.isEmpty) {
      _showSnack("Please enter an amount.");
      return;
    }

    double? amount = double.tryParse(_amountController.text);
    if (amount == null) return;

    setState(() {
      _isLoading = true;
      _statusMessage = "Connecting to terminal...";
    });

    // 1. Connect
    bool connected = await _service.connect(_selectedPort!);
    if (!connected) {
      setState(() {
        _isLoading = false;
        _statusMessage = "Connection failed. Check Port.";
      });
      return;
    }

    // 2. Process
    setState(() => _statusMessage = "Follow instructions on POS...");
    
    // Generate unique reference
    String ref = "ORDA-${DateTime.now().millisecondsSinceEpoch}";
    
    PaymentResponse result = await _service.processPayment(amount, ref);

    // 3. Handle Result
    setState(() {
      _isLoading = false;
      _statusMessage = result.success ? "Transaction Successful" : "Transaction Failed";
      
      // Add to History
      _history.insert(0, {
        "time": DateFormat('HH:mm:ss').format(DateTime.now()),
        "amount": amount,
        "status": result.success ? "SUCCESS" : "FAILED",
        "message": result.message,
        "card": result.maskedPan ?? "N/A"
      });
    });

    _showResultDialog(result);
    
    // Clean up
    _service.disconnect();
  }

  void _showResultDialog(PaymentResponse response) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(response.success ? "Payment Approved" : "Payment Declined"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("Message: ${response.message}"),
            if (response.maskedPan != null) Text("Card: ${response.maskedPan}"),
            if (response.cardHolder != null) Text("Holder: ${response.cardHolder}"),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text("Close"))
        ],
      ),
    );
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text("OrdaPOS Payment")),
      body: !_isDeviceSupported 
      ? _buildUnsupportedView() : Row(
        children: [
          // LEFT PANEL: Controls
          Expanded(
            flex: 2,
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Port Selection Section
                  Container(
                    padding: EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text("Terminal Connection", style: TextStyle(fontWeight: FontWeight.bold)),
                            IconButton(
                              icon: Icon(Icons.refresh), 
                              onPressed: _refreshPorts,
                              tooltip: "Refresh Ports",
                            )
                          ],
                        ),
                        DropdownButtonFormField<String>(
                          value: _selectedPort,
                          decoration: InputDecoration(
                            labelText: "Select USB/COM Port",
                            border: OutlineInputBorder(),
                            helperText: "Select the port connected to Moniepoint POS"
                          ),
                          items: _ports.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
                          onChanged: (val) => setState(() => _selectedPort = val),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: 30),
                  
                  // Payment Section
                  TextField(
                    controller: _amountController,
                    keyboardType: TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: "Enter Amount",
                      prefixText: "₦ ",
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 20)
                    ),
                    style: TextStyle(fontSize: 24),
                  ),
                  SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 60,
                    child: ElevatedButton.icon(
                      icon: _isLoading 
                        ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2)) 
                        : Icon(Icons.payment),
                      label: Text(_isLoading ? "Processing..." : "CHARGE CARD"),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue[800],
                        foregroundColor: Colors.white,
                        textStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)
                      ),
                      onPressed: _isLoading ? null : _handlePayment,
                    ),
                  ),
                  SizedBox(height: 10),
                  Center(child: Text(_statusMessage, style: TextStyle(color: Colors.grey[700]))),
                ],
              ),
            ),
          ),
          
          // RIGHT PANEL: History
          Expanded(
            flex: 1,
            child: Container(
              color: Colors.grey[100],
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Text("Recent Transactions", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  ),
                  Expanded(
                    child: ListView.separated(
                      itemCount: _history.length,
                      separatorBuilder: (ctx, i) => Divider(),
                      itemBuilder: (ctx, i) {
                        final tx = _history[i];
                        return ListTile(
                          leading: Icon(
                            tx['status'] == 'SUCCESS' ? Icons.check_circle : Icons.error,
                            color: tx['status'] == 'SUCCESS' ? Colors.green : Colors.red,
                          ),
                          title: Text("₦${tx['amount']}"),
                          subtitle: Text("${tx['time']} - ${tx['message']}"),
                          trailing: Text(tx['card'], style: TextStyle(fontSize: 12, color: Colors.grey)),
                        );
                      },
                    ),
                  )
                ],
              ),
            ),
          )
        ],
      ),
    );
  }
}

// A simple fallback view for unsupported devices
  Widget _buildUnsupportedView() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.usb_off, size: 80, color: Colors.grey),
          SizedBox(height: 20),
          Text(
            "POS Terminal Feature Unavailable",
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          SizedBox(height: 10),
          Text("This feature is only available on Windows devices\nwith a connected Moniepoint Terminal."),
        ],
      ),
    );
}