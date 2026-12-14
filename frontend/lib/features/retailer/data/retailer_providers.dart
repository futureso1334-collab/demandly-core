import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import 'offline_sale_queue.dart';

final offlineSaleQueueProvider = Provider<OfflineSaleQueue>((ref) =>
    OfflineSaleQueue(ref.watch(sharedPrefsProvider), ref.watch(apiClientProvider)));
