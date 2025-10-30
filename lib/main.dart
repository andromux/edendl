import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

// ============================================================================
// MAIN APP
// ============================================================================
class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Release Downloader',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.light,
        ),
        textTheme: GoogleFonts.interTextTheme(),
        cardTheme: CardThemeData(
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        appBarTheme: const AppBarTheme(
          centerTitle: true,
          elevation: 0,
          backgroundColor: Colors.transparent,
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
        ),
        textTheme: GoogleFonts.interTextTheme(ThemeData.dark().textTheme),
        cardTheme: CardThemeData(
          elevation: 4,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        appBarTheme: const AppBarTheme(
          centerTitle: true,
          elevation: 0,
          backgroundColor: Colors.transparent,
        ),
      ),
      themeMode: ThemeMode.system,
      home: const HomeScreen(),
    );
  }
}

// ============================================================================
// MODELS
// ============================================================================
class Release {
  final String tagName;
  final String name;
  final String body;
  final String publishedAt;
  final bool prerelease;
  final List<Asset> assets;
  final String htmlUrl;

  Release({
    required this.tagName,
    required this.name,
    required this.body,
    required this.publishedAt,
    required this.prerelease,
    required this.assets,
    required this.htmlUrl,
  });

  factory Release.fromJson(Map<String, dynamic> json) {
    return Release(
      tagName: json['tag_name'] ?? '',
      name: json['name'] ?? json['tag_name'] ?? 'Sin nombre',
      body: json['body'] ?? 'Sin descripción',
      publishedAt: json['published_at'] ?? '',
      prerelease: json['prerelease'] ?? false,
      assets: (json['assets'] as List?)?.map((a) => Asset.fromJson(a)).toList() ?? [],
      htmlUrl: json['html_url'] ?? '',
    );
  }
}

class Asset {
  final String name;
  final int size;
  final int downloadCount;
  final String browserDownloadUrl;

  Asset({
    required this.name,
    required this.size,
    required this.downloadCount,
    required this.browserDownloadUrl,
  });

  factory Asset.fromJson(Map<String, dynamic> json) {
    return Asset(
      name: json['name'] ?? '',
      size: json['size'] ?? 0,
      downloadCount: json['download_count'] ?? 0,
      browserDownloadUrl: json['browser_download_url'] ?? '',
    );
  }

  String get formattedSize {
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(2)} KB';
    if (size < 1024 * 1024 * 1024) return '${(size / (1024 * 1024)).toStringAsFixed(2)} MB';
    return '${(size / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

class DownloadTask {
  final Asset asset;
  final String savePath;
  double progress;
  DownloadStatus status;
  String? error;

  DownloadTask({
    required this.asset,
    required this.savePath,
    this.progress = 0,
    this.status = DownloadStatus.downloading,
    this.error,
  });
}

enum DownloadStatus { downloading, completed, failed, canceled }

// ============================================================================
// SERVICES
// ============================================================================
class GitHubService {
  final String owner;
  final String repo;
  final String? token;

  GitHubService({required this.owner, required this.repo, this.token});

  Map<String, String> get _headers {
    final headers = {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'Flutter-Release-Downloader',
    };
    if (token != null && token!.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Future<Release> getLatestRelease() async {
    final url = Uri.parse('https://api.github.com/repos/$owner/$repo/releases/latest');
    final response = await http.get(url, headers: _headers);
    if (response.statusCode == 200) {
      return Release.fromJson(jsonDecode(response.body));
    }
    throw Exception('Error: ${response.statusCode}');
  }

  Future<List<Release>> getAllReleases() async {
    final url = Uri.parse('https://api.github.com/repos/$owner/$repo/releases?per_page=50');
    final response = await http.get(url, headers: _headers);
    if (response.statusCode == 200) {
      return (jsonDecode(response.body) as List).map((j) => Release.fromJson(j)).toList();
    }
    throw Exception('Error: ${response.statusCode}');
  }
}

class DownloadService {
  static final Dio _dio = Dio();

  static Future<String> getDownloadPath() async {
    if (Platform.isWindows) {
      final userProfile = Platform.environment['USERPROFILE'];
      if (userProfile != null) {
        final dir = Directory('$userProfile\\Downloads');
        if (!await dir.exists()) await dir.create(recursive: true);
        return dir.path;
      }
    } else if (Platform.isLinux) {
      final home = Platform.environment['HOME'];
      if (home != null) {
        final dir = Directory('$home/Downloads');
        if (!await dir.exists()) await dir.create(recursive: true);
        return dir.path;
      }
    }
    throw Exception('No se pudo determinar carpeta de descargas');
  }

  static Future<void> downloadAsset(
    Asset asset,
    String savePath, {
    Function(int, int)? onProgress,
    CancelToken? cancelToken,
  }) async {
    await _dio.download(
      asset.browserDownloadUrl,
      '$savePath/${asset.name}',
      onReceiveProgress: onProgress,
      cancelToken: cancelToken,
    );
  }
}

// ============================================================================
// HOME SCREEN
// ============================================================================
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  GitHubService? _github;
  Release? _latestRelease;
  bool _isLoading = false;
  String? _error;
  final Map<String, DownloadTask> _downloads = {};
  final Map<String, CancelToken> _cancelTokens = {};

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  Future<void> _loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final owner = prefs.getString('repo_owner');
    final repo = prefs.getString('repo_name');
    final token = prefs.getString('github_token');
    
    if (owner != null && repo != null) {
      setState(() {
        _github = GitHubService(owner: owner, repo: repo, token: token);
      });
      await _fetchLatest();
    } else {
      _showConfigDialog();
    }
  }

  Future<void> _fetchLatest() async {
    if (_github == null) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final release = await _github!.getLatestRelease();
      setState(() {
        _latestRelease = release;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  void _showConfigDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => _ConfigDialog(
        onSave: (owner, repo, token) async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('repo_owner', owner);
          await prefs.setString('repo_name', repo);
          if (token.isNotEmpty) {
            await prefs.setString('github_token', token);
          }
          setState(() {
            _github = GitHubService(owner: owner, repo: repo, token: token);
          });
          await _fetchLatest();
        },
      ),
    );
  }

  Future<void> _downloadAsset(Asset asset) async {
    final key = asset.name;
    try {
      final savePath = await DownloadService.getDownloadPath();
      final cancelToken = CancelToken();
      
      setState(() {
        _cancelTokens[key] = cancelToken;
        _downloads[key] = DownloadTask(asset: asset, savePath: savePath);
      });

      await DownloadService.downloadAsset(
        asset,
        savePath,
        onProgress: (received, total) {
          if (_downloads.containsKey(key) && mounted) {
            setState(() {
              _downloads[key]!.progress = (received / total) * 100;
            });
          }
        },
        cancelToken: cancelToken,
      );

      // Asegurar que llegue al 100%
      if (_downloads.containsKey(key) && mounted) {
        setState(() {
          _downloads[key]!.progress = 100;
          _downloads[key]!.status = DownloadStatus.completed;
        });
        
        // Esperar un momento para que se vea el 100%
        await Future.delayed(const Duration(milliseconds: 300));
        
        // Mostrar notificación
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  const Icon(Icons.check_circle, color: Colors.white),
                  const SizedBox(width: 12),
                  Expanded(child: Text('✅ ${asset.name} descargado')),
                ],
              ),
              backgroundColor: Colors.green,
              duration: const Duration(seconds: 2),
            ),
          );
        }
        
        // Auto-limpiar después de 2 segundos
        await Future.delayed(const Duration(seconds: 2));
        if (mounted && _downloads.containsKey(key)) {
          setState(() {
            _downloads.remove(key);
            _cancelTokens.remove(key);
          });
        }
      }
    } catch (e) {
      if (_downloads.containsKey(key) && mounted) {
        setState(() {
          _downloads[key]!.status = DownloadStatus.failed;
          _downloads[key]!.error = e.toString();
        });
        
        // Mostrar error
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  const Icon(Icons.error, color: Colors.white),
                  const SizedBox(width: 12),
                  Expanded(child: Text('❌ Error: ${asset.name}')),
                ],
              ),
              backgroundColor: Colors.red,
              duration: const Duration(seconds: 3),
            ),
          );
        }
      }
    } finally {
      _cancelTokens.remove(key);
    }
  }

  Future<void> _downloadAll() async {
    if (_latestRelease == null) return;
    
    final totalFiles = _latestRelease!.assets.length;
    var completed = 0;
    
    for (var asset in _latestRelease!.assets) {
      await _downloadAsset(asset);
      completed++;
      
      // Mostrar progreso general
      if (mounted && completed < totalFiles) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('📦 Descargando... $completed/$totalFiles archivos'),
            duration: const Duration(seconds: 1),
          ),
        );
      }
    }
    
    // Notificación final
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle, color: Colors.white),
              const SizedBox(width: 12),
              Text('✅ Todos los archivos descargados ($totalFiles)'),
            ],
          ),
          backgroundColor: Colors.green,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(FontAwesomeIcons.github, size: 24),
            SizedBox(width: 12),
            Text('Release Downloader'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(FontAwesomeIcons.clockRotateLeft),
            tooltip: 'Historial',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => AllReleasesScreen(github: _github!),
                ),
              );
            },
          ),
          IconButton(
            icon: Badge(
              label: Text('${_downloads.length}'),
              isLabelVisible: _downloads.isNotEmpty,
              child: const Icon(FontAwesomeIcons.download),
            ),
            tooltip: 'Descargas',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => DownloadsScreen(
                    downloads: _downloads,
                    onCancel: (key) {
                      if (_cancelTokens.containsKey(key)) {
                        _cancelTokens[key]?.cancel();
                      }
                      if (mounted) {
                        setState(() {
                          if (_downloads.containsKey(key)) {
                            _downloads[key]!.status = DownloadStatus.canceled;
                          }
                        });
                      }
                    },
                    onRemove: (key) {
                      if (mounted) {
                        setState(() {
                          _downloads.remove(key);
                          _cancelTokens.remove(key);
                        });
                      }
                    },
                  ),
                ),
              );
              // Forzar actualización al regresar de la pantalla de descargas
              if (mounted) {
                setState(() {});
              }
            },
          ),
          IconButton(
            icon: const Icon(FontAwesomeIcons.gear),
            tooltip: 'Configuración',
            onPressed: _showConfigDialog,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _github == null
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(FontAwesomeIcons.github, size: 80, color: theme.colorScheme.primary.withOpacity(0.5)),
                  const SizedBox(height: 24),
                  Text('Configura un repositorio', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: _showConfigDialog,
                    icon: const Icon(FontAwesomeIcons.gear),
                    label: const Text('Configurar'),
                  ),
                ],
              ),
            )
          : _isLoading
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(color: theme.colorScheme.primary),
                      const SizedBox(height: 24),
                      Text('Cargando última release...', style: theme.textTheme.bodyLarge),
                    ],
                  ),
                )
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(FontAwesomeIcons.triangleExclamation, size: 64, color: theme.colorScheme.error),
                            const SizedBox(height: 24),
                            Text('Error', style: theme.textTheme.headlineSmall?.copyWith(color: theme.colorScheme.error)),
                            const SizedBox(height: 16),
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 24),
                            ElevatedButton.icon(
                              onPressed: _fetchLatest,
                              icon: const Icon(FontAwesomeIcons.arrowsRotate),
                              label: const Text('Reintentar'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : _latestRelease == null
                      ? const Center(child: Text('No hay releases'))
                      : RefreshIndicator(
                          onRefresh: _fetchLatest,
                          child: SingleChildScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _ReleaseCard(
                                  release: _latestRelease!,
                                  onDownload: _downloadAsset,
                                ),
                                const SizedBox(height: 24),
                                _RichTextDisplay(
                                  title: 'Notas de la versión',
                                  content: _latestRelease!.body,
                                ),
                              ],
                            ),
                          ),
                        ),
      floatingActionButton: _latestRelease?.assets.isNotEmpty == true
          ? FloatingActionButton.extended(
              onPressed: _downloadAll,
              icon: const Icon(FontAwesomeIcons.download),
              label: Text(_latestRelease!.assets.length == 1
                  ? 'Descargar'
                  : 'Descargar todo (${_latestRelease!.assets.length})'),
            )
          : null,
    );
  }
}

// ============================================================================
// ALL RELEASES SCREEN
// ============================================================================
class AllReleasesScreen extends StatefulWidget {
  final GitHubService github;
  const AllReleasesScreen({super.key, required this.github});

  @override
  State<AllReleasesScreen> createState() => _AllReleasesScreenState();
}

class _AllReleasesScreenState extends State<AllReleasesScreen> {
  List<Release> _releases = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    try {
      final releases = await widget.github.getAllReleases();
      setState(() {
        _releases = releases;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Todas las Releases')),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _releases.length,
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: _ReleaseCard(release: _releases[i], isCompact: true),
              ),
            ),
    );
  }
}

// ============================================================================
// DOWNLOADS SCREEN
// ============================================================================
class DownloadsScreen extends StatefulWidget {
  final Map<String, DownloadTask> downloads;
  final Function(String) onCancel;
  final Function(String) onRemove;

  const DownloadsScreen({
    super.key,
    required this.downloads,
    required this.onCancel,
    required this.onRemove,
  });

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Actualizar la UI cada 500ms mientras hay descargas activas
    _timer = Timer.periodic(const Duration(milliseconds: 500), (timer) {
      if (mounted && widget.downloads.values.any((d) => d.status == DownloadStatus.downloading)) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Descargas')),
      body: widget.downloads.isEmpty
          ? const Center(child: Text('No hay descargas'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: widget.downloads.entries.map((e) {
                return _DownloadTaskCard(
                  key: ValueKey(e.key),
                  task: e.value,
                  onCancel: () => widget.onCancel(e.key),
                  onRemove: () => widget.onRemove(e.key),
                  onOpenFolder: () async {
                    final uri = Uri.file(e.value.savePath);
                    await launchUrl(uri);
                  },
                );
              }).toList(),
            ),
    );
  }
}

// ============================================================================
// WIDGETS
// ============================================================================
class _ConfigDialog extends StatefulWidget {
  final Function(String owner, String repo, String token) onSave;
  const _ConfigDialog({required this.onSave});

  @override
  State<_ConfigDialog> createState() => _ConfigDialogState();
}

class _ConfigDialogState extends State<_ConfigDialog> {
  final _formKey = GlobalKey<FormState>();
  final _ownerCtrl = TextEditingController();
  final _repoCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 500),
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Configurar Repositorio', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
              const SizedBox(height: 24),
              TextFormField(
                controller: _ownerCtrl,
                decoration: const InputDecoration(
                  labelText: 'Propietario',
                  hintText: 'microsoft',
                  prefixIcon: Icon(FontAwesomeIcons.user),
                  border: OutlineInputBorder(),
                ),
                validator: (v) => v?.isEmpty == true ? 'Requerido' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _repoCtrl,
                decoration: const InputDecoration(
                  labelText: 'Repositorio',
                  hintText: 'vscode',
                  prefixIcon: Icon(FontAwesomeIcons.codeCommit),
                  border: OutlineInputBorder(),
                ),
                validator: (v) => v?.isEmpty == true ? 'Requerido' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _tokenCtrl,
                decoration: const InputDecoration(
                  labelText: 'Token (opcional)',
                  prefixIcon: Icon(FontAwesomeIcons.key),
                  border: OutlineInputBorder(),
                ),
                obscureText: true,
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    onPressed: () {
                      if (_formKey.currentState!.validate()) {
                        widget.onSave(_ownerCtrl.text, _repoCtrl.text, _tokenCtrl.text);
                        Navigator.pop(context);
                      }
                    },
                    child: const Text('Guardar'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReleaseCard extends StatelessWidget {
  final Release release;
  final bool isCompact;
  final Function(Asset)? onDownload;

  const _ReleaseCard({required this.release, this.isCompact = false, this.onDownload});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: release.prerelease ? Colors.orange.withOpacity(0.2) : theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        release.prerelease ? FontAwesomeIcons.flask : FontAwesomeIcons.tag,
                        size: 14,
                        color: release.prerelease ? Colors.orange : theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        release.tagName,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: release.prerelease ? Colors.orange : theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(FontAwesomeIcons.arrowUpRightFromSquare, size: 18),
                  onPressed: () => launchUrl(Uri.parse(release.htmlUrl)),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(release.name, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(
              DateFormat('dd MMM yyyy, HH:mm').format(DateTime.parse(release.publishedAt)),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface.withOpacity(0.6)),
            ),
            if (!isCompact && release.assets.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 16),
              Text('Archivos (${release.assets.length})', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              ...release.assets.map((asset) => _AssetTile(asset: asset, onDownload: onDownload)),
            ],
          ],
        ),
      ),
    );
  }
}

class _AssetTile extends StatelessWidget {
  final Asset asset;
  final Function(Asset)? onDownload;

  const _AssetTile({required this.asset, this.onDownload});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.3),
        borderRadius: BorderRadius.circular(12),
      ),
      child: ListTile(
        leading: Icon(_getFileIcon(asset.name), color: theme.colorScheme.primary),
        title: Text(asset.name, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text('${asset.formattedSize} • ${asset.downloadCount} descargas'),
        trailing: onDownload != null
            ? IconButton(
                icon: const Icon(FontAwesomeIcons.download),
                onPressed: () => onDownload!(asset),
              )
            : null,
      ),
    );
  }

  IconData _getFileIcon(String name) {
    final ext = name.split('.').last.toLowerCase();
    return switch (ext) {
      'zip' || 'tar' || 'gz' => FontAwesomeIcons.fileZipper,
      'exe' || 'msi' => FontAwesomeIcons.windows,
      'dmg' => FontAwesomeIcons.apple,
      'deb' || 'rpm' => FontAwesomeIcons.linux,
      _ => FontAwesomeIcons.file,
    };
  }
}

class _RichTextDisplay extends StatefulWidget {
  final String title;
  final String content;

  const _RichTextDisplay({required this.title, required this.content});

  @override
  State<_RichTextDisplay> createState() => _RichTextDisplayState();
}

class _RichTextDisplayState extends State<_RichTextDisplay> {
  bool _isExpanded = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _isExpanded = !_isExpanded),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  Icon(FontAwesomeIcons.fileLines, size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(child: Text(widget.title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold))),
                  Icon(_isExpanded ? FontAwesomeIcons.chevronUp : FontAwesomeIcons.chevronDown, size: 16),
                ],
              ),
            ),
          ),
          if (_isExpanded) ...[
            const Divider(height: 1),
            Container(
              constraints: const BoxConstraints(maxHeight: 600),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: MarkdownBody(
                  data: widget.content,
                  selectable: true,
                  onTapLink: (text, href, title) {
                    if (href != null) launchUrl(Uri.parse(href));
                  },
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DownloadTaskCard extends StatefulWidget {
  final DownloadTask task;
  final VoidCallback onCancel;
  final VoidCallback onRemove;
  final VoidCallback onOpenFolder;

  const _DownloadTaskCard({
    super.key,
    required this.task,
    required this.onCancel,
    required this.onRemove,
    required this.onOpenFolder,
  });

  @override
  State<_DownloadTaskCard> createState() => _DownloadTaskCardState();
}

class _DownloadTaskCardState extends State<_DownloadTaskCard> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusColor = _getStatusColor(widget.task.status, theme);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(_getStatusIcon(widget.task.status), color: statusColor, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.task.asset.name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                      Text(_getStatusText(widget.task.status), style: TextStyle(color: statusColor, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
            if (widget.task.status == DownloadStatus.downloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: widget.task.progress / 100),
              const SizedBox(height: 8),
              Text('${widget.task.progress.toStringAsFixed(1)}%', style: theme.textTheme.bodySmall),
            ],
            if (widget.task.error != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(FontAwesomeIcons.triangleExclamation, size: 14, color: theme.colorScheme.error),
                    const SizedBox(width: 8),
                    Expanded(child: Text(widget.task.error!, style: TextStyle(color: theme.colorScheme.error, fontSize: 12))),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (widget.task.status == DownloadStatus.downloading)
                  TextButton.icon(
                    onPressed: widget.onCancel,
                    icon: Icon(FontAwesomeIcons.xmark, size: 16, color: theme.colorScheme.error),
                    label: Text('Cancelar', style: TextStyle(color: theme.colorScheme.error)),
                  ),
                if (widget.task.status == DownloadStatus.completed) ...[
                  TextButton.icon(
                    onPressed: widget.onOpenFolder,
                    icon: const Icon(FontAwesomeIcons.folderOpen, size: 16),
                    label: const Text('Abrir carpeta'),
                  ),
                  const SizedBox(width: 8),
                ],
                if (widget.task.status != DownloadStatus.downloading)
                  TextButton.icon(
                    onPressed: () {
                      widget.onRemove();
                      // Forzar reconstrucción inmediata
                      if (mounted) {
                        setState(() {});
                      }
                    },
                    icon: const Icon(FontAwesomeIcons.trash, size: 16),
                    label: const Text('Limpiar'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  IconData _getStatusIcon(DownloadStatus status) {
    return switch (status) {
      DownloadStatus.downloading => FontAwesomeIcons.arrowDown,
      DownloadStatus.completed => FontAwesomeIcons.circleCheck,
      DownloadStatus.failed => FontAwesomeIcons.circleXmark,
      DownloadStatus.canceled => FontAwesomeIcons.ban,
    };
  }

  Color _getStatusColor(DownloadStatus status, ThemeData theme) {
    return switch (status) {
      DownloadStatus.downloading => theme.colorScheme.primary,
      DownloadStatus.completed => Colors.green,
      DownloadStatus.failed => theme.colorScheme.error,
      DownloadStatus.canceled => Colors.grey,
    };
  }

  String _getStatusText(DownloadStatus status) {
    return switch (status) {
      DownloadStatus.downloading => 'Descargando',
      DownloadStatus.completed => 'Completado',
      DownloadStatus.failed => 'Error',
      DownloadStatus.canceled => 'Cancelado',
    };
  }
}