part of 'developer.dart';

final _httpProfiles = <Map<String, dynamic>>[];

void addHttpClientProfilingData(Map<String, dynamic> requestProfile) =>
    _httpProfiles.add(requestProfile);

List<Map<String, dynamic>> getHttpClientProfilingData() => _httpProfiles;
