import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:unyo/domain/entities/torrent/torrent_status.dart';

void main() {
  test('reads the files from a TorrServer answer', () {
    final TorrentStatusModel status = TorrentStatusModel.fromJson(jsonDecode('''
{"title":"Show - 12.mkv","category":"","poster":"","data":"{}","timestamp":1798783039,"name":"Show - 12.mkv",
"hash":"58a1f310111f91f8b3fbad9ec39ae327354c9e18","stat":3,"stat_string":"Torrent working","torrent_size":986240078,
"download_speed":53.9609886873845,"total_peers":507,"pending_peers":500,"active_peers":16,"connected_seeders":15,
"bytes_written":10188,"bytes_read":70808,"file_stats":[{"id":1,"path":"Show - 12.mkv","length":986240078}]}
''') as Map<String, dynamic>);

    expect(status.fileStats.single.id, 1);
    expect(status.fileStats.single.path, 'Show - 12.mkv');
    expect(status.torrentSize, 986240078);
    expect(status.totalPeers, 507);
    expect(status.statString, 'Torrent working');
  });

  test('reads the short answer before the metadata arrived', () {
    final TorrentStatusModel status = TorrentStatusModel.fromJson(
      jsonDecode('{"title":"","category":"","poster":"","timestamp":1,'
          '"hash":"58a1f310111f91f8b3fbad9ec39ae327354c9e18","stat":1,"stat_string":"Torrent getting info"}')
      as Map<String, dynamic>,
    );

    expect(status.name, isEmpty);
    expect(status.fileStats, isEmpty);
  });
}
