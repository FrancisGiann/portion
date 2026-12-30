import 'dart:async';
import 'dart:io';

import 'models.dart';
import 'off_food.dart';
import 'retail_code.dart';
import 'online.dart';
import 'store.dart';

export 'off_food.dart' show parseBarcodeFood;
export 'retail_code.dart';

enum BarcodeStatus {
  found,
  notFound,
  unavailable,
  invalidNutrition,
  storageError,
}

class BarcodeResult {
  final BarcodeStatus status;
  final Food? food;
  const BarcodeResult(this.status, [this.food]);
}

class BarcodeLookup {
  final TrackerStore store;
  final OnlineFoods online;
  final Map<String, Future<BarcodeResult>> _inFlight = {};
  BarcodeLookup(this.store, this.online);

  Future<BarcodeResult> lookup(String input) {
    final code = canonicalRetailCode(input);
    if (code == null) {
      return Future.value(const BarcodeResult(BarcodeStatus.notFound));
    }
    return _inFlight.putIfAbsent(code, () async {
      try {
        return await _lookup(code);
      } finally {
        _inFlight.remove(code);
      }
    });
  }

  Future<BarcodeResult> _lookup(String code) async {
    try {
      for (final id in [
        'barcode:$code',
        for (final alias in barcodeAliases(code)) 'off:$alias',
      ]) {
        final food = await store.food(id);
        if (food != null && food.valid) {
          return BarcodeResult(BarcodeStatus.found, food);
        }
      }
      final bundled = await store.foodByBarcode(code);
      if (bundled != null && bundled.valid) {
        return BarcodeResult(BarcodeStatus.found, bundled);
      }
    } catch (_) {
      return const BarcodeResult(BarcodeStatus.storageError);
    }
    final Map<String, dynamic>? product;
    try {
      product = await online.barcodeProduct(code);
    } on TimeoutException {
      return const BarcodeResult(BarcodeStatus.unavailable);
    } on IOException {
      return const BarcodeResult(BarcodeStatus.unavailable);
    } on FormatException {
      return const BarcodeResult(BarcodeStatus.invalidNutrition);
    } catch (_) {
      return const BarcodeResult(BarcodeStatus.unavailable);
    }
    if (product == null) return const BarcodeResult(BarcodeStatus.notFound);
    final food = parseBarcodeFood(product, code);
    if (food == null) {
      return const BarcodeResult(BarcodeStatus.invalidNutrition);
    }
    try {
      await store.cacheFood(food);
      return BarcodeResult(BarcodeStatus.found, food);
    } catch (_) {
      return const BarcodeResult(BarcodeStatus.storageError);
    }
  }
}
