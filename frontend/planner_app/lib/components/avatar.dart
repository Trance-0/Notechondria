part of notechondria_frontend;

class _RemoteMedia extends StatelessWidget {
  const _RemoteMedia({
    required this.imageUrl,
    required this.fallback,
  });

  final String imageUrl;
  final Widget fallback;

  bool get _isSvg {
    final lower = imageUrl.toLowerCase();
    return lower.endsWith('.svg') || lower.contains('.svg?');
  }

  @override
  Widget build(BuildContext context) {
    if (imageUrl.trim().isEmpty) {
      return fallback;
    }
    // `nc-folder:` URLs read through the folder (local folder 3.6, T4).
    if (_isSvg) {
      return folderAwareSvg(
        imageUrl,
        folder: _PlannerFolder.current,
        fit: BoxFit.cover,
        placeholderBuilder: (_) => fallback,
      );
    }
    return Image(
      image: folderAwareImageProvider(imageUrl, folder: _PlannerFolder.current),
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => fallback,
    );
  }
}
