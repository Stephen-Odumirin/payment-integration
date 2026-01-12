import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:async';
import 'package:flutter_libserialport/flutter_libserialport.dart';
import 'package:xml/xml.dart';

/// Response model to make UI handling easier
class PaymentResponse {
  final bool success;
  final String message;
  final String rawResponse;
  final String? maskedPan;
  final String? cardHolder;

  PaymentResponse({
    required this.success, 
    required this.message, 
    required this.rawResponse,
    this.maskedPan,
    this.cardHolder,
  });
}

class MoniepointService {
  SerialPort? _port;
  
  // Protocol Constants [cite: 165, 172, 186]
  static const int _ENQ = 0x05;
  static const int _ACK = 0x06;
  static const int _STX = 0x02;
  static const int _ETX = 0x03;
  static const int _CR  = 0x0D;

  
  /// Check if the current device supports Serial Communication
  bool get isSupported {
    try {
      // 1. Check OS: Only allow Windows (and maybe macOS for testing)
      if (!Platform.isWindows && !Platform.isMacOS) {
        return false;
      }

      // 2. Check Library: Try to access a safe property to see if the DLL loads
      // If the DLL is missing, this line will throw an Error.
      final ports = SerialPort.availablePorts; 
      return true;
    } catch (e) {
      print("Serial Port not supported on this device: $e");
      return false;
    }
  }
  
  /// Get available ports to populate your dropdown
  List<String> getAvailablePorts() {
    if (!isSupported) return [];
    return SerialPort.availablePorts;
  }

  /// Open the COM port selected by the user
  Future<bool> connect(String portName) async {
    try {
      if (_port != null) _port!.close();
      
      _port = SerialPort(portName);
      if (_port!.open(mode: SerialPortMode.readWrite)) {
        SerialPortConfig config = _port!.config;
        // Standard defaults for POS. Adjust if your specific device differs.
        config.baudRate = 9600; 
        config.bits = 8;
        config.stopBits = 1;
        config.parity = SerialPortParity.none;
        _port!.config = config;
        return true;
      }
    } catch (e) {
      print("Connection Error: $e");
    }
    return false;
  }

  void disconnect() {
    _port?.close();
    _port = null;
  }

  /// Handshake to verify this is the POS and NOT a printer [cite: 165, 167]
  Future<bool> performHandshake() async {
    if (_port == null || !_port!.isOpen) return false;

    try {
      // Send <ENQ><CR>
      _port!.write(Uint8List.fromList([_ENQ, _CR]));
      
      // Wait for <ACK>
      await Future.delayed(Duration(milliseconds: 500));
      final buffer = _port!.read(1024);
      
      if (buffer.contains(_ACK)) {
        return true; 
      }
    } catch (e) {
      print("Handshake error: $e");
    }
    return false;
  }

  /// The main payment method
  Future<PaymentResponse> processPayment(double amount, String reference) async {
    if (_port == null || !_port!.isOpen) {
      return PaymentResponse(success: false, message: "Port not open", rawResponse: "");
    }

    // 1. Handshake first to ensure device is ready
    bool ready = await performHandshake();
    if (!ready) {
      return PaymentResponse(
        success: false, 
        message: "Device not responding. Check cable or port.", 
        rawResponse: ""
      );
    }

    // 2. Construct XML [cite: 176-180]
    final xmlBody = '''<?xml version="1.0"?>
      <Request>
      <TransactionType>1</TransactionType>
      <Amount>${amount.toStringAsFixed(2)}</Amount>
      <MerchantReference>$reference</MerchantReference>
      </Request>''';

    // 3. Wrap in framing bytes: <STX> XML <CR><ETX><CR>
    List<int> bytes = [];
    bytes.add(_STX);
    bytes.addAll(utf8.encode(xmlBody));
    bytes.add(_CR);
    bytes.add(_ETX);
    bytes.add(_CR);

    // 4. Send
    try {
      _port!.write(Uint8List.fromList(bytes));
    } catch (e) {
      return PaymentResponse(success: false, message: "Write Failed: $e", rawResponse: "");
    }

    // 5. Read Response (Polling loop)
    // We poll because user interaction (entering PIN) takes time.
    List<int> fullResponse = [];
    int attempts = 0;
    const maxAttempts = 60; // 60 seconds timeout roughly

    while (attempts < maxAttempts) {
      await Future.delayed(Duration(seconds: 1));
      if (_port!.bytesAvailable > 0) {
        fullResponse.addAll(_port!.read(_port!.bytesAvailable));
        
        // Check if we have the end of the message
        // Simple check: does it contain </Response>?
        String partialStr = utf8.decode(fullResponse, allowMalformed: true);
        if (partialStr.contains("</Response>")) {
          return _parseResponse(partialStr);
        }
      }
      attempts++;
    }

    return PaymentResponse(success: false, message: "Transaction Timeout", rawResponse: "");
  }

  /// Parse the XML response from the terminal [cite: 191-204]
  PaymentResponse _parseResponse(String xmlStr) {
    try {
      // Clean up any non-XML framing bytes if necessary
      int startIndex = xmlStr.indexOf("<?xml");
      int endIndex = xmlStr.lastIndexOf(">") + 1;
      if (startIndex == -1 || endIndex == -1) throw Exception("Invalid XML format");
      
      String cleanXml = xmlStr.substring(startIndex, endIndex);
      final document = XmlDocument.parse(cleanXml);
      
      final responseCode = document.findAllElements('ResponseCode').first.innerText;
      final message = document.findAllElements('ResponseMessage').firstOrNull?.innerText ?? "Processed";
      final maskedPan = document.findAllElements('MaskedPan').firstOrNull?.innerText;
      final cardHolder = document.findAllElements('CardHolderName').firstOrNull?.innerText;

      // 00 is the only success code [cite: 205]
      bool isSuccess = responseCode == '00'; 
      
      return PaymentResponse(
        success: isSuccess,
        message: isSuccess ? "Approved" : "Declined (Code: $responseCode)",
        rawResponse: cleanXml,
        maskedPan: maskedPan,
        cardHolder: cardHolder,
      );

    } catch (e) {
      return PaymentResponse(success: false, message: "Parsing Error: $e", rawResponse: xmlStr);
    }
  }
}