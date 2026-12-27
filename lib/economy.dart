import 'dart:math';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'session.dart';

/// App-side mirror of the Coins economy: balances, levels, shop,
/// ledger and promises. Server is the source of truth; this only caches
/// the last read and forwards writes with a fresh idempotency key.
final eco = Eco();

class Eco extends ChangeNotifier {
  EconomySummary? summary;
  List<LedgerEntry> ledger = const [];
  List<ShopItem> items = const [];
  List<CustomReward> custom = const [];
  int customMax = 1000;
  List<PromiseItem> promises = const [];
  bool loading = false;
  String? error;

  int _gen = 0;
  static final _rand = Random();
  static int _counter = 0;

  /// Client idempotency key: [A-Za-z0-9-_:], 8-120 characters.
  static String newIdem(String prefix) {
    final now = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final r = _rand.nextInt(1 << 30).toRadixString(36);
    final c = (_counter++).toRadixString(36);
    return '$prefix-$now-$r-$c';
  }

  bool get ready => summary != null;

  /// The agreed bird name; "Pip" until the couple agrees on one.
  String get petName => summary?.petName ?? 'Pip';

  /// Pending name suggestion and whether it is ours (vs the partner's).
  String? get petProposal => summary?.petNameProposal;
  bool get petProposalMine => summary?.petNameProposalMine ?? false;

  Future<void> refresh() async {
    if (!api.configured || !Couple.paired) {
      clear();
      return;
    }
    final gen = ++_gen;
    loading = true;
    try {
      final (s, l, shop, p) = await (
        api.economy(),
        api.ledger(),
        api.shop(),
        api.promises(),
      ).wait;
      if (gen != _gen) return;
      summary = s;
      ledger = l;
      items = shop.items;
      custom = shop.custom;
      customMax = shop.customMax;
      promises = p;
      error = null;
    } catch (e) {
      if (gen == _gen) {
        error = e is ApiException ? e.message : 'Could not load Coins.';
      }
    }
    if (gen == _gen) {
      loading = false;
      notifyListeners();
    }
  }

  void clear() {
    _gen++;
    summary = null;
    ledger = const [];
    items = const [];
    custom = const [];
    promises = const [];
    loading = false;
    error = null;
    notifyListeners();
  }

  Future<void> moveToJar(int amount) async {
    await api.jarMove(amount, newIdem('jar'));
    await refresh();
  }

  Future<Map<String, dynamic>> buy(
    String key, {
    String target = '',
    String payFrom = 'personal',
  }) async {
    final res = await api.buyItem(
      key,
      target: target,
      payFrom: payFrom,
      idem: newIdem('buy'),
    );
    await refresh();
    return res;
  }

  Future<void> buyCustom(String rewardId) async {
    await api.buyCustomReward(rewardId, newIdem('custom'));
    await refresh();
  }

  Future<void> createCustom(
    String title,
    String? description,
    int price,
  ) async {
    await api.createCustomReward(
      title,
      description,
      price,
      newIdem('customnew'),
    );
    await refresh();
  }

  Future<void> deactivateCustom(String rewardId) async {
    await api.deleteCustomReward(rewardId);
    await refresh();
  }

  Future<void> equipPip({String? accessory, String? habitat}) async {
    await api.equipPip(accessory: accessory, habitat: habitat);
    await refresh();
  }

  Future<void> promiseAct(
    String id,
    String action, {
    DateTime? startsAt,
  }) async {
    await api.promiseAction(id, action, startsAt: startsAt);
    await refresh();
  }

  /// Owned Pip wardrobe / habitat grants, in shop order.
  List<ShopItem> get ownedPipItems =>
      items.where((i) => i.category == 'pip' && i.owned).toList();

  /// Paid widget looks this user owns (grants like 'look:midnight').
  Set<String> get ownedLooks => {
    for (final i in items)
      if (i.category == 'look' && i.owned) i.grant,
  };

  List<ShopItem> byCategory(String category) =>
      items.where((i) => i.category == category).toList();
}
