String feedEventCoverAsset(String? eventId) {
  final photo = switch (eventId) {
    'd32111fd-8580-48bc-9ab6-c7f4afb96301' => 'stitch-feed-mangroves.jpg',
    'd32111fd-8580-48bc-9ab6-c7f4afb96302' => 'stitch-feed-health.jpg',
    'd32111fd-8580-48bc-9ab6-c7f4afb96303' => 'stitch-feed-mural.jpg',
    _ => 'unlad_pier.jpg',
  };
  return 'assets/images/cavite/$photo';
}
