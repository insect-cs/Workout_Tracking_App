import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/motivational_quotes_service.dart';
import '../theme/app_colors.dart';

/// Bottom-sheet menu that shows the motivational quotes for push
/// reminders (calorie, water, workout) and lets the user shuffle or fetch
/// a random quote from the API.
///
/// Quotes are generated randomly from the local pool; the "Fetch from API"
/// action tries the quotable.io endpoint and adds the fetched quote to the
/// list when the network is available.
class MotivationalQuotesMenu extends StatefulWidget {
  const MotivationalQuotesMenu({super.key, this.fetchQuote});

  /// Optional loader for tests; defaults to
  /// [MotivationalQuotes.fetchQuoteFromApi].
  final Future<MotivationalQuote?> Function()? fetchQuote;

  @override
  State<MotivationalQuotesMenu> createState() => _MotivationalQuotesMenuState();
}

class _MotivationalQuotesMenuState extends State<MotivationalQuotesMenu> {
  late List<MotivationalQuote> _quotes;
  MotivationalQuote? _currentQuote;
  bool _fetchingApi = false;

  @override
  void initState() {
    super.initState();
    _quotes = MotivationalQuotes.localQuotes;
    _currentQuote = MotivationalQuotes.randomQuote();
  }

  /// Picks a new random quote from the local pool.
  void _shuffle() {
    setState(() => _currentQuote = MotivationalQuotes.randomQuote());
  }

  /// Tries to fetch one random quote from the API; falls back silently
  /// to the local quotes when the request fails.
  Future<void> _fetchRandomFromApi() async {
    setState(() => _fetchingApi = true);
    try {
      final loader =
          widget.fetchQuote ?? MotivationalQuotes.fetchQuoteFromApi;
      final quote = await loader();
      if (quote != null && mounted) {
        setState(() {
          if (!_quotes.contains(quote)) {
            _quotes = [..._quotes, quote];
          }
          _currentQuote = quote;
        });
      }
    } catch (_) {
      // API unavailable: stay with the local quotes.
    }
    if (mounted) {
      setState(() => _fetchingApi = false);
    }
  }

  String _topicLabel(MotivationalQuote quote) {
    switch (quote.topic) {
      case ReminderTopic.calorie:
        return 'Calorie goal';
      case ReminderTopic.water:
        return 'Water goal';
      case ReminderTopic.workout:
        return 'Workout for the day';
      case null:
        return 'General';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('motivational-quotes-menu'),
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 440),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.orangeBorder),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'MOTIVATIONAL QUOTES',
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                    color: AppColors.primaryOrange,
                  ),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 18),
                tooltip: 'Close',
              ),
            ],
          ),
          const SizedBox(height: 12),
          // The currently shown (random) quote.
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.orangeSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.orangeBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Current quote',
                  style: GoogleFonts.inter(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.6,
                    color: AppColors.textSlate,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '“${_currentQuote?.text ?? ''}”',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppColors.textWhite,
                    height: 1.4,
                  ),
                ),
                if (_currentQuote?.topic != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.cardSurface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.orangeBorder),
                    ),
                    child: Text(
                      _topicLabel(_currentQuote!),
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: AppColors.primaryOrange,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _shuffle,
                  icon: const Icon(Icons.shuffle, size: 16),
                  label: const Text('Shuffle'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _fetchRandomFromApi,
                  icon: const Icon(Icons.cloud_download, size: 16),
                  label: Text(
                    _fetchingApi ? 'Fetching…' : 'Fetch from API',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Every quote in the menu.
          Flexible(
            child: ListView.builder(
              itemCount: _quotes.length,
              itemBuilder: (context, index) {
                final quote = _quotes[index];
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceLow,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        quote.text,
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.textWhite,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _topicLabel(quote),
                        style: GoogleFonts.inter(
                          fontSize: 9,
                          color: AppColors.textSlate,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
