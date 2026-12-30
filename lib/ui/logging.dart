import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/food_search.dart';
import '../data/barcode.dart';
import '../data/models.dart';
import '../data/online.dart';
import '../data/tracker.dart';
import 'common.dart';
import 'palettes.dart';

Future<void> openSearch(BuildContext context, Tracker t) async {
  await Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => SearchPage(t)));
}

void savedFeedback(BuildContext context, Tracker t, LogEntry entry) {
  if (!context.mounted) return;
  HapticFeedback.lightImpact();
  final milestone = t.takeMilestone();
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: const Duration(seconds: 6),
      content: Row(
        children: [
          const Icon(Icons.check_circle_outline, size: 19),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              milestone == null
                  ? '${entry.name} · ~${kcalText(entry.nutrition.kcal)} kcal'
                  : 'Milestone · $milestone',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            onPressed: () {
              messenger.hideCurrentSnackBar();
              editEntry(context, t, entry);
            },
            child: const Text('Edit'),
          ),
          TextButton(
            onPressed: () async {
              messenger.hideCurrentSnackBar();
              try {
                await t.undoAdd(entry.id);
                HapticFeedback.mediumImpact();
              } catch (_) {
                if (context.mounted) failure(context);
              }
            },
            child: const Text('Undo'),
          ),
        ],
      ),
    ),
  );
}

Future<void> showPortions(BuildContext context, Tracker t, Food food) async {
  final entry = await showModalBottomSheet<LogEntry>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => PortionSheet(t, food),
  );
  if (entry != null && context.mounted) savedFeedback(context, t, entry);
}

class SearchPage extends StatefulWidget {
  final Tracker t;
  final bool picker;
  final OnlineFoods? online;
  const SearchPage(this.t, {super.key, this.picker = false, this.online});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final input = TextEditingController();
  late final online = widget.online ?? OnlineFoods();
  static const barcodeChannel = MethodChannel(
    'com.giann.calorie_tracker/barcode',
  );
  late final barcodeLookup = BarcodeLookup(widget.t.store, online);
  bool barcodeBusy = false;
  bool barcodeLoading = false;
  Timer? debounce;
  final scroll = ScrollController();
  FoodCursor? nextPage;
  bool loadingMore = false;
  int generation = 0;
  List<Food> local = [];
  final remote = <OnlineProvider, List<Food>>{};
  final pending = <OnlineProvider>{};
  final providerErrors = <OnlineProvider>{};
  final onlineNext = <OnlineProvider, int>{};
  final onlineFailed = <OnlineProvider, int>{};
  final onlineSeen = <OnlineProvider, Set<String>>{};
  bool loading = false, localFailed = false;
  String query = '';
  @override
  void initState() {
    super.initState();
    scroll.addListener(_onScroll);
    _local('');
  }

  @override
  void dispose() {
    debounce?.cancel();
    scroll.dispose();
    input.dispose();
    super.dispose();
  }

  void changed(String value) {
    query = value.trim();
    generation++;
    debounce?.cancel();
    setState(() {
      local = [];
      nextPage = null;
      loadingMore = false;
      remote.clear();
      pending.clear();
      providerErrors.clear();
      onlineNext.clear();
      onlineFailed.clear();
      onlineSeen.clear();
      loading = false;
      localFailed = false;
    });
    if (scroll.hasClients) scroll.jumpTo(0);
    debounce = Timer(const Duration(milliseconds: 250), () => _local(query));
  }

  Future<void> _local(String q) async {
    final token = generation;
    try {
      final page = await widget.t.store.searchPage(q);
      if (mounted && token == generation) {
        setState(() {
          local = page.foods;
          nextPage = page.next;
          localFailed = false;
        });
      }
    } catch (_) {
      if (mounted && token == generation) setState(() => localFailed = true);
    }
  }

  void _onScroll() {
    if (scroll.hasClients && scroll.position.extentAfter < 400) {
      loadMore();
    }
  }

  Future<void> loadMore() async {
    final cursor = nextPage;
    if (cursor == null || loadingMore) return;
    final token = generation;
    setState(() => loadingMore = true);
    try {
      final page = await widget.t.store.searchPage(query, after: cursor);
      if (!mounted || token != generation) return;
      setState(() {
        final ids = local.map((food) => food.id).toSet();
        local.addAll(page.foods.where((food) => ids.add(food.id)));
        nextPage = page.next;
      });
    } catch (_) {
      if (mounted && token == generation) setState(() => localFailed = true);
    } finally {
      if (mounted && token == generation) setState(() => loadingMore = false);
    }
  }

  Future<void> submit() async {
    debounce?.cancel();
    if (loading && input.text.trim() == query) return;
    final q = input.text.trim(), token = ++generation;
    query = q;
    setState(() {
      loading = true;
      loadingMore = false;
      providerErrors.clear();
      remote.clear();
      onlineNext.clear();
      onlineFailed.clear();
      onlineSeen.clear();
    });
    if (q.isEmpty) {
      await _local(q);
      if (mounted && token == generation) setState(() => loading = false);
      return;
    }
    await _local(q);
    if (!mounted || token != generation) return;
    await requestOnline(q, token, {
      for (final provider in OnlineProvider.values) provider: 1,
    }, first: true);
  }

  Future<void> requestOnline(
    String q,
    int token,
    Map<OnlineProvider, int> pages, {
    bool first = false,
  }) async {
    if (pages.isEmpty || !mounted || token != generation) return;
    setState(() {
      pending.addAll(pages.keys);
      providerErrors.removeAll(pages.keys);
      for (final provider in pages.keys) {
        onlineFailed.remove(provider);
      }
      loading = true;
    });
    final unfinished = pages.keys.toSet();
    try {
      final results = first ? online.search(q) : online.searchPages(q, pages);
      await for (final result in results) {
        if (!mounted || token != generation) return;
        if (!unfinished.contains(result.provider) ||
            pages[result.provider] != result.page) {
          continue;
        }
        unfinished.remove(result.provider);
        setState(() {
          final provider = result.provider;
          pending.remove(provider);
          onlineNext.remove(provider);
          if (result.failed) {
            providerErrors.add(provider);
            onlineFailed[provider] = result.page;
          } else {
            providerErrors.remove(provider);
            onlineFailed.remove(provider);
            final foods = result.foods!;
            final existing = remote.putIfAbsent(provider, () => []);
            final ids = existing.map((food) => food.id).toSet();
            existing.addAll(foods.where((food) => ids.add(food.id)));
            final seen = onlineSeen.putIfAbsent(provider, () => {});
            final raw = result.rawIds.isEmpty
                ? foods.map((food) => food.id).toSet()
                : result.rawIds;
            final progressed = raw.any((id) => !seen.contains(id));
            seen.addAll(raw);
            if (result.hasMore && progressed) {
              onlineNext[provider] = result.page + 1;
            }
          }
          loading = pending.isNotEmpty;
        });
      }
    } catch (_) {
      // A stream failure leaves its unfinished pages available for retry.
    } finally {
      if (mounted && token == generation) {
        setState(() {
          for (final provider in unfinished) {
            pending.remove(provider);
            providerErrors.add(provider);
            onlineNext.remove(provider);
            onlineFailed[provider] = pages[provider]!;
          }
          loading = pending.isNotEmpty;
        });
      }
    }
  }

  void loadMoreOnline() {
    final pages = Map<OnlineProvider, int>.fromEntries(
      onlineNext.entries.where((entry) => !pending.contains(entry.key)),
    );
    requestOnline(query, generation, pages);
  }

  void retryOnline() {
    final pages = Map<OnlineProvider, int>.fromEntries(
      onlineFailed.entries.where((entry) => !pending.contains(entry.key)),
    );
    requestOnline(query, generation, pages);
  }

  Future<String?> enterBarcode({String? message}) => showDialog<String>(
    context: context,
    builder: (_) => BarcodeEntryDialog(message: message),
  );

  Future<void> scanBarcode({bool manual = false}) async {
    if (barcodeBusy) return;
    setState(() => barcodeBusy = true);
    try {
      String? code;
      String? message;
      if (!manual) {
        try {
          final result = await barcodeChannel.invokeMapMethod<String, dynamic>(
            'scan',
          );
          final status = result?['status'];
          if (status == 'cancelled') return;
          if (status == 'scanned') {
            code = canonicalRetailCode(result?['code']?.toString() ?? '');
          }
          if (status == 'denied') message = 'Camera permission was denied. Enter the digits printed below the barcode.';
          if (status == 'unavailable') message = 'The camera is unavailable. Enter the digits printed below the barcode.';
        } on PlatformException {
          message = 'The camera is unavailable. Enter the barcode manually.';
        } on MissingPluginException {
          message = 'The camera is unavailable. Enter the barcode manually.';
        }
      }
      if (!mounted) return;
      code ??= await enterBarcode(message: message);
      if (code == null || !mounted) return;
      setState(() => barcodeLoading = true);
      final result = await barcodeLookup.lookup(code);
      if (!mounted) return;
      setState(() => barcodeLoading = false);
      if (result.status == BarcodeStatus.found) {
        await select(result.food!);
        return;
      }
      final label = switch (result.status) {
        BarcodeStatus.notFound =>
          'This barcode was not found in Open Food Facts.',
        BarcodeStatus.unavailable => 'Open Food Facts could not be reached. Check your connection or enter the label.',
        BarcodeStatus.invalidNutrition =>
          'This product has no usable nutrition information.',
        BarcodeStatus.storageError =>
          'The local food database could not be accessed.',
        BarcodeStatus.found => '',
      };
      final action = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Barcode lookup'),
          content: Text(label),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
            if (result.status != BarcodeStatus.storageError)
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Enter label'),
              ),
          ],
        ),
      );
      if (action != true || !mounted) return;
      final food = await showModalBottomSheet<Food>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => BarcodeLabelSheet(widget.t, code!),
      );
      if (food != null && mounted) await select(food);
    } finally {
      if (mounted) {
        setState(() {
          barcodeBusy = false;
          barcodeLoading = false;
        });
      }
    }
  }

  Future<void> select(Food f) async {
    if (widget.picker) {
      final result = await showModalBottomSheet<Selection>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => PortionSheet(widget.t, f, picker: true),
      );
      if (result != null && mounted) Navigator.pop(context, result);
    } else {
      await showPortions(context, widget.t, f);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = palette(widget.t);
    final needle = query.toLowerCase();
    final saved = widget.t.servings
        .where((s) => s.name.toLowerCase().contains(needle))
        .toList();
    final combos = widget.t.combos
        .where((s) => s.name.toLowerCase().contains(needle))
        .toList();
    final foodIds = local.map((food) => food.id).toSet();
    final onlineFoods = [
      for (final foods in remote.values)
        for (final food in foods)
          if (foodIds.add(food.id)) food,
    ];
    final header = <Widget>[
      if (saved.isNotEmpty) ...[
        Eyebrow('Personal servings', p.dim),
        for (final s in saved)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.bookmark_outline, color: p.accent),
            title: Text(s.name),
            subtitle: Text(s.portion),
            onTap: () async {
              final f = await widget.t.store.food(s.foodId);
              if (f == null || !context.mounted) return;
              final selection = Selection(
                f,
                s.basisQuantity,
                '${s.name} · ${s.portion}',
              );
              if (widget.picker) {
                Navigator.pop(context, selection);
                return;
              }
              try {
                final e = await widget.t.directLog(
                  'serving:${s.id}',
                  (id) => widget.t.logSelection(selection, id),
                );
                if (e != null && context.mounted) {
                  savedFeedback(context, widget.t, e);
                }
              } catch (_) {
                if (context.mounted) failure(context);
              }
            },
          ),
      ],
      if (combos.isNotEmpty && !widget.picker) ...[
        Eyebrow('Saved combos', p.dim),
        for (final c in combos)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.layers_outlined, color: p.accent),
            title: Text(c.name),
            subtitle: const Text('Meal combo'),
            onTap: () async {
              try {
                final e = await widget.t.directLog(
                  'combo:${c.id}',
                  (id) => logCombo(widget.t, c, id),
                );
                if (e != null && context.mounted) {
                  savedFeedback(context, widget.t, e);
                }
              } catch (_) {
                if (context.mounted) failure(context);
              }
            },
          ),
      ],
      Eyebrow(query.isEmpty ? 'Food library' : 'Local results', p.dim),
    ];
    final footer = <Widget>[
      if (nextPage != null)
        TextButton(
          onPressed: loadingMore ? null : loadMore,
          child: Text(loadingMore ? 'Loading…' : 'Load more'),
        ),
      if (local.isEmpty && query.isNotEmpty)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text('No local matches', style: TextStyle(color: p.dim)),
        ),
      if (query.isNotEmpty)
        TextButton.icon(
          onPressed: loading ? null : submit,
          icon: const Icon(Icons.public),
          label: const Text('Search online'),
        ),
      if (loading) const LinearProgressIndicator(),
      if (localFailed)
        Text('Local search is unavailable.', style: TextStyle(color: p.dim)),
      if (providerErrors.isNotEmpty)
        Text(
          '${providerErrors.map((p) => p == OnlineProvider.usda ? 'USDA' : 'Open Food Facts').join(' and ')} search unavailable. Available results remain visible.',
          style: TextStyle(color: p.dim),
        ),
      if (onlineFoods.isNotEmpty) ...[
        Eyebrow('Online results', p.dim),
        for (final f in onlineFoods) FoodTile(f, onTap: () => select(f)),
      ],
      if (onlineNext.keys.any((provider) => !pending.contains(provider)))
        TextButton(
          onPressed: loadMoreOnline,
          child: const Text('Load more online results'),
        ),
      if (onlineFailed.keys.any((provider) => !pending.contains(provider)))
        TextButton(
          onPressed: retryOnline,
          child: const Text('Retry online results'),
        ),
      if (!widget.picker)
        TextButton.icon(
          onPressed: () async {
            final e = await showModalBottomSheet<LogEntry>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (_) => CustomEntrySheet(widget.t),
            );
            if (e != null && context.mounted) {
              savedFeedback(context, widget.t, e);
            }
          },
          icon: const Icon(Icons.edit_note),
          label: const Text('Enter custom calories'),
        ),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.picker ? 'Choose a food' : 'Log food'),
        actions: [
          if (!widget.picker)
            IconButton(
              tooltip: 'Custom calories',
              icon: const Icon(Icons.edit_note),
              onPressed: () async {
                final e = await showModalBottomSheet<LogEntry>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => CustomEntrySheet(widget.t),
                );
                if (e != null && context.mounted) {
                  savedFeedback(context, widget.t, e);
                }
              },
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
            child: TextField(
              controller: input,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: changed,
              onSubmitted: (_) => submit(),
              decoration: InputDecoration(
                hintText: 'Search rice, adobo, a brand…',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: input.text.isNotEmpty
                    ? IconButton(
                        onPressed: () {
                          input.clear();
                          changed('');
                        },
                        icon: const Icon(Icons.close),
                      )
                    : null,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: barcodeBusy ? null : () => scanBarcode(),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Scan barcode'),
                  ),
                ),
                TextButton(
                  onPressed: barcodeBusy
                      ? null
                      : () => scanBarcode(manual: true),
                  child: const Text('Enter code'),
                ),
              ],
            ),
          ),
          if (barcodeLoading) const LinearProgressIndicator(),
          Expanded(
            child: ListView.builder(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              itemCount: header.length + local.length + footer.length,
              itemBuilder: (context, index) {
                if (index < header.length) return header[index];
                final foodIndex = index - header.length;
                if (foodIndex < local.length) {
                  final food = local[foodIndex];
                  return FoodTile(food, onTap: () => select(food));
                }
                return footer[foodIndex - local.length];
              },
            ),
          ),
        ],
      ),
    );
  }
}

class BarcodeEntryDialog extends StatefulWidget {
  final String? message;
  const BarcodeEntryDialog({super.key, this.message});

  @override
  State<BarcodeEntryDialog> createState() => _BarcodeEntryDialogState();
}

class _BarcodeEntryDialogState extends State<BarcodeEntryDialog> {
  final controller = TextEditingController();
  bool upce = false;
  String? error;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void submit() {
    final code = upce
        ? expandUpce(controller.text.trim())
        : canonicalRetailCode(controller.text);
    if (code == null) {
      setState(
        () => error = upce
            ? 'Enter a valid eight-digit UPC-E code.'
            : 'Enter a valid 8, 12 or 13 digit code.',
      );
    } else {
      Navigator.pop(context, code);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Enter barcode'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.message != null) Text(widget.message!),
          TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(
              labelText: 'EAN or UPC digits',
              errorText: error,
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('This is a UPC-E code'),
            value: upce,
            onChanged: (value) => setState(() => upce = value ?? false),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(onPressed: submit, child: const Text('Look up')),
    ],
  );
}

class FoodTile extends StatelessWidget {
  final Food food;
  final VoidCallback onTap;
  const FoodTile(this.food, {super.key, required this.onTap});
  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.restaurant_outlined),
    title: Text(
      food.brand.isEmpty ? food.name : '${food.brand} · ${food.name}',
    ),
    subtitle: Text(
      '~${kcalText(food.nutrition.kcal)} kcal / ${formatQuantity(food.basisQuantity)} ${food.basisUnit}',
    ),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );
}

class PortionSheet extends StatefulWidget {
  final Tracker t;
  final Food food;
  final bool picker;
  const PortionSheet(this.t, this.food, {super.key, this.picker = false});
  @override
  State<PortionSheet> createState() => _PortionSheetState();
}

class _PortionSheetState extends State<PortionSheet> {
  late final String id = newId();
  late final List<PortionUnit> quickUnits = _quickUnits(widget.food);
  int unitIndex = 0;

  static List<PortionUnit> _quickUnits(Food food) {
    final measures = food.portionUnits;
    final named = measures.where(
      (u) =>
          u.unit != food.basisUnit || u.unit == 'piece' || u.unit == 'serving',
    );
    final choices = named.isEmpty ? measures : named.toList();
    int priority(PortionUnit u) => switch (u.unit.toLowerCase()) {
      'bottle' || 'can' => 0,
      'package' when food.basisUnit == 'mL' => 1,
      'piece' => 2,
      'serving' => 3,
      'package' => 5,
      _ => 4,
    };
    return [
      for (var rank = 0; rank <= 5; rank++)
        ...choices.where((u) => priority(u) == rank),
    ];
  }

  bool busy = false;
  String? error;
  Future<void> choose(Selection selection) async {
    if (busy) return;
    if (widget.picker) {
      Navigator.pop(context, selection);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final e = await widget.t.logSelection(selection, id);
      if (mounted) Navigator.pop(context, e);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Save failed. Please retry.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.food, p = palette(widget.t);
    final unit = quickUnits[unitIndex];
    final pieces = unit.unit == 'piece';
    final choices = pieces
        ? [1.0, 2.0, 3.0]
        : unit.unit == 'serving'
        ? [.5, 1.0, 1.5, 2.0]
        : unit.unit == 'g' && f.units.isEmpty
        ? <double>[1]
        : [.5, 1.0, 1.5];
    return Padding(
      padding: EdgeInsets.only(
        left: 22,
        right: 22,
        top: 20,
        bottom: 20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: p.line,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Eyebrow('Choose a portion', p.accent),
            const SizedBox(height: 5),
            Text(
              f.brand.isEmpty ? f.name : '${f.brand} · ${f.name}',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                color: p.text,
                letterSpacing: -.8,
              ),
            ),
            Text(
              '${f.preparation.isEmpty ? '' : '${f.preparation} · '}${f.estimated ? 'Estimated nutrition' : 'Nutrition'}',
              style: TextStyle(color: p.dim),
            ),
            const SizedBox(height: 16),
            if (quickUnits.length > 1) ...[
              Wrap(
                spacing: 8,
                children: [
                  for (var i = 0; i < quickUnits.length; i++)
                    ChoiceChip(
                      label: Text(
                        f.basisUnit == 'mL' && quickUnits[i].unit != 'mL'
                            ? '${quickUnits[i].unit} · ${formatQuantity(quickUnits[i].basisQuantity)} mL'
                            : quickUnits[i].unit,
                      ),
                      selected: unitIndex == i,
                      onSelected: busy
                          ? null
                          : (_) => setState(() => unitIndex = i),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            for (var i = 0; i < choices.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Builder(
                  builder: (_) {
                    final factor = choices[i];
                    final selection = Selection.fromUnit(f, unit, factor);
                    return PressScale(
                      reduced: reduced(context, widget.t),
                      onTap: busy ? null : () => choose(selection),
                      child: Panel(
                        p,
                        padding: EdgeInsets.zero,
                        child: ListTile(
                          enabled: !busy,
                          title: Text(
                            selection.portion,
                            style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: unit.unit != f.basisUnit
                              ? Text(
                                  '${formatQuantity(selection.basisQuantity)} ${f.basisUnit}',
                                )
                              : null,
                          trailing: Text(
                            '~${kcalText(selection.nutrition.kcal)} kcal',
                            style: TextStyle(
                              color: p.accent,
                              fontFeatures: tabular,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            TextButton.icon(
              onPressed: busy
                  ? null
                  : () async {
                      final selection = await showModalBottomSheet<Selection>(
                        context: context,
                        isScrollControlled: true,
                        useSafeArea: true,
                        builder: (_) => PortionEditor(widget.t, f),
                      );
                      if (selection != null && mounted) await choose(selection);
                    },
              icon: const Icon(Icons.tune),
              label: const Text('More options'),
            ),
            Text(
              '${f.source} · per ${formatQuantity(f.basisQuantity)} ${f.basisUnit}',
              style: TextStyle(fontSize: 12, color: p.dim),
            ),
          ],
        ),
      ),
    );
  }
}

class PortionEditor extends StatefulWidget {
  final Tracker t;
  final Food food;
  final Selection? initial;
  const PortionEditor(this.t, this.food, {super.key, this.initial});
  @override
  State<PortionEditor> createState() => _PortionEditorState();
}

class _PortionEditorState extends State<PortionEditor> {
  static String editableQuantity(double amount) => amount.isFinite
      ? double.parse(amount.toStringAsPrecision(12))
            .toString()
            .replaceFirst(RegExp(r'\.0$'), '')
      : '';

  late final List<PortionUnit> units = [
    widget.food.base,
    ...widget.food.portionUnits.where(
      (u) => u.unit.toLowerCase() != widget.food.basisUnit.toLowerCase(),
    ),
  ];
  late int index = _initialIndex();
  int _initialIndex() {
    final label = widget.initial?.portion.toLowerCase().trim();
    if (label == null) return 0;
    for (var i = 0; i < units.length; i++) {
      final unit = units[i].unit.toLowerCase();
      if (label.endsWith(' $unit') || label.endsWith(' ${unit}s')) return i;
    }
    return 0;
  }

  late final TextEditingController qty = TextEditingController(
    text: editableQuantity(
      widget.initial == null
          ? units[index].quantity
          : widget.initial!.basisQuantity /
                units[index].basisQuantity *
                units[index].quantity,
    ),
  );
  late double _basis =
      widget.initial?.basisQuantity ?? units[index].basisQuantity;
  bool get valid =>
      double.tryParse(qty.text) != null &&
      double.parse(qty.text).isFinite &&
      double.parse(qty.text) > 0 &&
      _basis.isFinite &&
      _basis > 0 &&
      _basis <= 1000000;
  double get basis => _basis;
  void updateAmount(String value) {
    final q = double.tryParse(value);
    _basis = q == null
        ? 0
        : q / units[index].quantity * units[index].basisQuantity;
  }

  void changeUnit(int? next) {
    if (next == null) return;
    final b = basis;
    setState(() {
      index = next;
      if (b.isFinite && b > 0 && b <= 1000000) {
        final amount = b / units[index].basisQuantity * units[index].quantity;
        qty.text = editableQuantity(amount);
      } else {
        qty.text = formatQuantity(units[index].quantity);
        _basis = units[index].basisQuantity;
      }
    });
  }

  @override
  void dispose() {
    qty.dispose();
    super.dispose();
  }

  Selection get selection => Selection(
    widget.food,
    basis,
    portionLabel(double.parse(qty.text), units[index].unit),
  );
  Future<void> savePersonal() async {
    final name = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Name this serving'),
        content: TextField(
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'My rice bowl'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              if (name.text.trim().isNotEmpty) {
                Navigator.pop(ctx, name.text.trim());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    name.dispose();
    if (result == null || !mounted) return;
    try {
      await widget.t.store.saveServing(
        PersonalServing(
          newId(),
          result,
          widget.food.id,
          basis,
          selection.portion,
        ),
        cachedFood: widget.food,
      );
      await widget.t.refresh();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) failure(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = palette(widget.t);
    final n = valid ? widget.food.forBasis(basis) : null;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        22,
        22,
        22,
        22 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionTitle('Custom portion', p),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: qty,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (value) => setState(() => updateAmount(value)),
                    decoration: const InputDecoration(labelText: 'Amount'),
                  ),
                ),
                const SizedBox(width: 12),
                DropdownButton<int>(
                  value: index,
                  items: [
                    for (var i = 0; i < units.length; i++)
                      DropdownMenuItem(value: i, child: Text(units[i].unit)),
                  ],
                  onChanged: changeUnit,
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final m in [.5, 1.0, 1.5, 2.0])
                  ActionChip(
                    label: Text('${formatQuantity(m)}×'),
                    onPressed: () {
                      setState(() {
                        qty.text = formatQuantity(units[index].quantity * m);
                        updateAmount(qty.text);
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (n != null)
              Text(
                '~${kcalText(n.kcal)} kcal · P ${n.protein?.round().toString() ?? '—'} · C ${n.carbs?.round().toString() ?? '—'} · F ${n.fat?.round().toString() ?? '—'}',
                style: TextStyle(color: p.accent, fontFeatures: tabular),
              ),
            const SizedBox(height: 16),
            PrimaryButton(
              p,
              'Use portion',
              valid ? () => Navigator.pop(context, selection) : null,
            ),
            TextButton(
              onPressed: valid ? savePersonal : null,
              child: const Text('Save as personal serving'),
            ),
          ],
        ),
      ),
    );
  }
}

class BarcodeLabelSheet extends StatefulWidget {
  final Tracker t;
  final String code;
  const BarcodeLabelSheet(this.t, this.code, {super.key});
  @override
  State<BarcodeLabelSheet> createState() => _BarcodeLabelSheetState();
}

class _BarcodeLabelSheetState extends State<BarcodeLabelSheet> {
  final name = TextEditingController();
  final kcal = TextEditingController();
  final protein = TextEditingController();
  final carbs = TextEditingController();
  final fat = TextEditingController();
  final quantity = TextEditingController(text: '100');
  String unit = 'g';
  bool busy = false;
  String? error;
  bool get valid {
    final q = double.tryParse(quantity.text);
    final k = double.tryParse(kcal.text);
    bool optional(TextEditingController c) =>
        c.text.trim().isEmpty || validAmount(double.tryParse(c.text));
    return name.text.trim().isNotEmpty &&
        validAmount(q) &&
        q! > 0 &&
        q <= 100000 &&
        validAmount(k) &&
        k! <= 100000 &&
        optional(protein) &&
        optional(carbs) &&
        optional(fat);
  }

  @override
  void dispose() {
    for (final c in [name, kcal, protein, carbs, fat, quantity]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (!valid || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final food = Food(
      id: 'barcode:${widget.code}',
      name: name.text.trim(),
      source: 'User-entered label',
      sourceId: widget.code,
      basisUnit: unit,
      basisQuantity: double.parse(quantity.text),
      nutrition: Nutrition(
        double.parse(kcal.text),
        double.tryParse(protein.text),
        double.tryParse(carbs.text),
        double.tryParse(fat.text),
      ),
      estimated: false,
    );
    try {
      await widget.t.store.cacheFood(food);
      if (mounted) Navigator.pop(context, food);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Could not save the label. Please retry.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = palette(widget.t);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        22,
        22,
        22,
        22 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionTitle('Enter product label', p),
            Text('Barcode ${widget.code}'),
            TextField(
              controller: name,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Product name'),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: quantity,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Label quantity',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                DropdownButton<String>(
                  value: unit,
                  items: [
                    for (final u in ['g', 'mL', 'serving'])
                      DropdownMenuItem(value: u, child: Text(u)),
                  ],
                  onChanged: (u) => setState(() {
                    unit = u!;
                    if (unit == 'serving') quantity.text = '1';
                  }),
                ),
              ],
            ),
            for (final field in [
              (kcal, 'Calories (kcal)'),
              (protein, 'Protein (g, optional)'),
              (carbs, 'Carbohydrates (g, optional)'),
              (fat, 'Fat (g, optional)'),
            ])
              TextField(
                controller: field.$1,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: field.$2),
              ),
            const SizedBox(height: 16),
            PrimaryButton(
              p,
              'Save label and choose portion',
              valid && !busy ? save : null,
            ),
            if (error != null) Text(error!),
          ],
        ),
      ),
    );
  }
}

class CustomEntrySheet extends StatefulWidget {
  final Tracker t;
  const CustomEntrySheet(this.t, {super.key});
  @override
  State<CustomEntrySheet> createState() => _CustomEntrySheetState();
}

class _CustomEntrySheetState extends State<CustomEntrySheet> {
  final name = TextEditingController(), calories = TextEditingController();
  final id = newId();
  double multiplier = 1;
  bool busy = false;
  String? error;
  bool get validCalories {
    final n = double.tryParse(calories.text);
    return validAmount(n) && n! <= 100000;
  }

  @override
  void dispose() {
    name.dispose();
    calories.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final n = double.tryParse(calories.text);
    if (busy || name.text.trim().isEmpty || !validCalories) {
      return;
    }
    setState(() => busy = true);
    try {
      final food = Food(
        id: 'custom:$id',
        name: name.text.trim(),
        source: 'User-entered calories',
        sourceId: id,
        basisUnit: 'serving',
        basisQuantity: 1,
        nutrition: Nutrition(n!, null, null, null),
      );
      final e = await widget.t.logSelection(
        Selection.fromUnit(food, food.base, multiplier),
        id,
      );
      if (mounted) Navigator.pop(context, e);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Save failed. Please retry.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = palette(widget.t);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        22,
        24,
        22,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionTitle('Custom calories', p),
            const SizedBox(height: 16),
            TextField(
              controller: name,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Food name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: calories,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Calories per serving',
                suffixText: 'kcal',
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                for (final m in [.5, 1.0, 1.5, 2.0])
                  ChoiceChip(
                    label: Text('${formatQuantity(m)}×'),
                    selected: multiplier == m,
                    onSelected: (_) => setState(() => multiplier = m),
                  ),
              ],
            ),
            if (validCalories)
              Text(
                '~${kcalText(double.parse(calories.text) * multiplier)} kcal',
                style: TextStyle(color: p.accent, fontFeatures: tabular),
              ),
            const SizedBox(height: 16),
            PrimaryButton(
              p,
              'Save entry',
              busy || name.text.trim().isEmpty || !validCalories ? null : save,
            ),
            if (error != null) Text(error!),
          ],
        ),
      ),
    );
  }
}

Future<void> editEntry(BuildContext context, Tracker t, LogEntry entry) async {
  final result = await showModalBottomSheet<LogEntry>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => EditEntrySheet(t, entry),
  );
  if (result != null && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Entry updated')));
  }
}

class EditEntrySheet extends StatefulWidget {
  final Tracker t;
  final LogEntry entry;
  const EditEntrySheet(this.t, this.entry, {super.key});
  @override
  State<EditEntrySheet> createState() => _EditEntrySheetState();
}

class _EditEntrySheetState extends State<EditEntrySheet> {
  late final TextEditingController name = TextEditingController(
    text: widget.entry.name,
  );
  late final TextEditingController portion = TextEditingController(
    text: widget.entry.portion,
  );
  late final TextEditingController calories = TextEditingController(
    text: widget.entry.nutrition.kcal.toStringAsFixed(2),
  );
  Selection? adjusted;
  bool busy = false;
  @override
  void dispose() {
    name.dispose();
    portion.dispose();
    calories.dispose();
    super.dispose();
  }

  Future<void> adjustPortion() async {
    final details = widget.entry.details;
    if (details?['kind'] != 'food') return;
    final food = Food.fromJson(
      Map<String, dynamic>.from(details!['food'] as Map),
    );
    final initial =
        adjusted ??
        Selection(food, number(details['basisQuantity'])!, portion.text);
    final result = await showModalBottomSheet<Selection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PortionEditor(widget.t, food, initial: initial),
    );
    if (result == null || !mounted) return;
    setState(() {
      adjusted = result;
      portion.text = result.portion;
      calories.text = result.nutrition.kcal.toStringAsFixed(2);
    });
  }

  Future<void> save() async {
    final n = double.tryParse(calories.text);
    if (busy ||
        name.text.trim().isEmpty ||
        portion.text.trim().isEmpty ||
        !validAmount(n) ||
        n! > 100000) {
      return;
    }
    setState(() => busy = true);
    final old = widget.entry;
    final expected = adjusted?.nutrition ?? old.nutrition;
    final unchangedCalories =
        n == double.parse(expected.kcal.toStringAsFixed(2));
    final nutrition = unchangedCalories
        ? expected
        : Nutrition(n, null, null, null);
    final changed = LogEntry(
      id: old.id,
      date: old.date,
      timestamp: old.timestamp,
      name: name.text.trim(),
      portion: portion.text.trim(),
      source: unchangedCalories ? old.source : 'User-adjusted calories',
      nutrition: nutrition,
      details: !unchangedCalories
          ? null
          : adjusted == null
          ? old.details
          : {
              'kind': 'food',
              'food': adjusted!.food.toJson(),
              'basisQuantity': adjusted!.basisQuantity,
            },
    );
    try {
      await widget.t.edit(changed);
      if (mounted) Navigator.pop(context, changed);
    } catch (_) {
      if (mounted) {
        setState(() => busy = false);
        failure(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = palette(widget.t);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        22,
        24,
        22,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionTitle('Edit entry', p),
            const SizedBox(height: 16),
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Food name'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: portion,
              decoration: const InputDecoration(labelText: 'Portion'),
            ),
            if (widget.entry.details?['kind'] == 'food')
              TextButton.icon(
                onPressed: adjustPortion,
                icon: const Icon(Icons.tune),
                label: const Text('Adjust measured portion'),
              ),
            const SizedBox(height: 10),
            TextField(
              controller: calories,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Calories',
                suffixText: 'kcal',
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Changing calories clears the original macro estimate.',
              style: TextStyle(color: p.dim, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Text(
              'Source · ${widget.entry.source}',
              style: TextStyle(color: p.dim, fontSize: 12),
            ),
            const SizedBox(height: 12),
            PrimaryButton(p, 'Save changes', busy ? null : save),
          ],
        ),
      ),
    );
  }
}

Future<LogEntry?> logCombo(Tracker t, Combo combo, String id) async {
  final selections = <Selection>[];
  for (final c in combo.components) {
    final food = await t.store.food(c['foodId'] as String);
    final q = number(c['basisQuantity']);
    if (food == null || q == null || !q.isFinite || q <= 0) {
      throw StateError('Missing component');
    }
    selections.add(Selection(food, q, c['portion'] as String? ?? 'Serving'));
  }
  final n = Nutrition.sum(selections.map((s) => s.nutrition));
  return t.logValue(
    id,
    combo.name,
    '1 combo',
    n,
    'Saved combo · ${selections.map((s) => '${s.food.name}: ${s.portion}').join(', ')}',
    cache: selections.map((s) => s.food).toList(),
    details: {
      'kind': 'combo',
      'components': selections
          .map((s) => {...s.toJson(), 'food': s.food.toJson()})
          .toList(),
    },
  );
}

class ComboBuilder extends StatefulWidget {
  final Tracker t;
  final Combo? existing;
  const ComboBuilder(this.t, {super.key, this.existing});
  @override
  State<ComboBuilder> createState() => _ComboBuilderState();
}

class _ComboBuilderState extends State<ComboBuilder> {
  late final name = TextEditingController(text: widget.existing?.name);
  final items = <Selection>[];
  bool busy = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    for (final c in widget.existing?.components ?? <Map<String, dynamic>>[]) {
      final f = await widget.t.store.food(c['foodId'] as String);
      final q = number(c['basisQuantity']);
      if (f != null && q != null) {
        items.add(Selection(f, q, c['portion'] as String? ?? 'Serving'));
      }
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> add() async {
    final selection = await Navigator.of(context).push<Selection>(
      MaterialPageRoute(builder: (_) => SearchPage(widget.t, picker: true)),
    );
    if (selection != null && mounted) setState(() => items.add(selection));
  }

  Future<void> save() async {
    if (busy || name.text.trim().isEmpty || items.isEmpty) return;
    setState(() => busy = true);
    try {
      await widget.t.store.saveCombo(
        Combo(
          widget.existing?.id ?? newId(),
          name.text.trim(),
          items.map((s) => s.toJson()).toList(),
        ),
        cache: items.map((s) => s.food).toList(),
      );
      await widget.t.refresh();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() => busy = false);
        failure(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = palette(widget.t),
        total = Nutrition.sum(items.map((s) => s.nutrition));
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Create combo' : 'Edit combo'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: name,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Combo name'),
          ),
          const SizedBox(height: 20),
          SectionTitle('Foods', p),
          for (var i = 0; i < items.length; i++)
            ListTile(
              title: Text(items[i].food.name),
              subtitle: Text(
                '${items[i].portion} · ~${kcalText(items[i].nutrition.kcal)} kcal',
              ),
              trailing: IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close),
                onPressed: () {
                  setState(() => items.removeAt(i));
                },
              ),
            ),
          TextButton.icon(
            onPressed: add,
            icon: const Icon(Icons.add),
            label: const Text('Add food'),
          ),
          const SizedBox(height: 16),
          Text(
            'Total · ~${kcalText(total.kcal)} kcal',
            style: TextStyle(
              color: p.accent,
              fontSize: 20,
              fontFeatures: tabular,
            ),
          ),
          const SizedBox(height: 16),
          PrimaryButton(
            p,
            'Save combo',
            busy || name.text.trim().isEmpty || items.isEmpty ? null : save,
          ),
          if (widget.existing != null)
            TextButton(
              onPressed: () async {
                await widget.t.store.deleteCombo(widget.existing!.id);
                await widget.t.refresh();
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text('Delete combo'),
            ),
        ],
      ),
    );
  }
}
