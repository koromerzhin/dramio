class Episode {
  const Episode({required this.number, required this.url});
  final int number;
  final String url;

  String get title => 'Épisode $number';
}