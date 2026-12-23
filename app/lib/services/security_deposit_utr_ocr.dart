import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

class PaymentProofOcrResult {
  const PaymentProofOcrResult({this.transactionRef, this.amountPaise});

  final String? transactionRef;
  final int? amountPaise;
}

PaymentProofOcrResult extractPaymentProofData(String recognizedText) {
  final lines = recognizedText
      .split(RegExp(r'[\r\n]+'))
      .map((line) => line.trim())
      .toList(growable: false);
  final utrPattern = RegExp(
    r'(^|[^0-9A-Za-z])((?:[0-9][\t \u00a0-]*){11}[0-9])(?![0-9A-Za-z])',
  );
  Iterable<String> extractUtrs(String text) => utrPattern
      .allMatches(text)
      .map((match) => match.group(2)!.replaceAll(RegExp(r'\D'), ''));
  final allUtrs = extractUtrs(recognizedText).toSet();
  String? transactionRef;

  if (allUtrs.length == 1) {
    transactionRef = allUtrs.single;
  } else if (allUtrs.length > 1) {
    final labelPattern = RegExp(
      r'\b(?:UTR|RRN|(?:UPI\s*)?(?:TRANSACTION|TXN)\s*'
      r'(?:ID|NO\.?|NUMBER|REFERENCE(?:\s*(?:ID|NO\.?|NUMBER))?)|'
      r'(?:UPI\s*)?REF(?:ERENCE)?(?:\s*(?:ID|NO\.?|NUMBER))?)\b',
      caseSensitive: false,
    );
    final labeledUtrs = <String>{};
    for (var index = 0; index < lines.length; index++) {
      final label = labelPattern.firstMatch(lines[index]);
      if (label == null) continue;
      final adjacentText = <String>[
        lines[index].substring(label.end),
        if (index + 1 < lines.length) lines[index + 1],
      ].join(' ');
      labeledUtrs.addAll(extractUtrs(adjacentText));
    }
    if (labeledUtrs.length == 1) transactionRef = labeledUtrs.single;
  }

  final amountPattern = RegExp(
    r'(?:₹|INR|Rs\.?)\s*([0-9][0-9,]*(?:\.\d{1,2})?)',
    caseSensitive: false,
  );
  final amounts = <int>{};
  for (final match in amountPattern.allMatches(recognizedText)) {
    final amount = _parseAmountPaise(match.group(1)!);
    if (amount != null) amounts.add(amount);
  }

  return PaymentProofOcrResult(
    transactionRef: transactionRef,
    amountPaise: amounts.length == 1 ? amounts.single : null,
  );
}

int? _parseAmountPaise(String value) {
  final normalized = value.replaceAll(',', '');
  final match = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(normalized);
  if (match == null) return null;
  final rupees = int.tryParse(match.group(1)!);
  final paise = int.tryParse((match.group(2) ?? '').padRight(2, '0'));
  if (rupees == null || paise == null) return null;
  final total = rupees * 100 + paise;
  return total <= 9007199254740991 ? total : null;
}

String? extractSecurityDepositUtr(String recognizedText) =>
    extractPaymentProofData(recognizedText).transactionRef;

class SecurityDepositUtrOcr {
  Future<PaymentProofOcrResult> recognizePaymentProof(String imagePath) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final image = InputImage.fromFilePath(imagePath);
      final recognizedText = await recognizer.processImage(image);
      return extractPaymentProofData(recognizedText.text);
    } finally {
      await recognizer.close();
    }
  }

  Future<String?> recognize(String imagePath) async =>
      (await recognizePaymentProof(imagePath)).transactionRef;
}
