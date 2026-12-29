import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:okanzo/domain/model/holding_schedule.dart';

/// Yahoo's answer for the daily [closes] of a fund, keyed by trading day.
http.Response chartResponse(
  Map<String, double> closes, {
  required double latestPrice,
}) => http.Response(
  jsonEncode(<String, Object?>{
    'chart': <String, Object?>{
      'result': <Object?>[
        <String, Object?>{
          'meta': <String, Object?>{
            'currency': 'INR',
            'symbol': 'NIFTYBEES.NS',
            'shortName': 'Nifty 50 BeES',
            'regularMarketPrice': latestPrice,
          },
          'timestamp': <int>[
            for (final String date in closes.keys)
              parseIsoDate(date)!.millisecondsSinceEpoch ~/ 1000,
          ],
          'indicators': <String, Object?>{
            'quote': <Object?>[
              <String, Object?>{'close': closes.values.toList()},
            ],
          },
        },
      ],
      'error': null,
    },
  }),
  200,
);
