import 'dart:convert';
import 'dart:io';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../core/util.dart';
import 'agenda.dart';
import 'models.dart';

/// Banco local: conversas, vídeos, gerações, calendário e configurações.
class AppDatabase {
  AppDatabase(this.db);
  final Database db;

  /// Chamado depois de cada alteração, para as telas se atualizarem.
  void Function()? onChange;
  void _changed() => onChange?.call();

  static Future<AppDatabase> open(String path, {DatabaseFactory? factory}) async => AppDatabase(await (factory ?? databaseFactoryFfi).openDatabase(path, options: OpenDatabaseOptions(
        version: schema, singleInstance: factory == null,
        onConfigure: (d) => d.execute('PRAGMA foreign_keys = ON'),
        onCreate: (d, _) async {
          for (final sql in _schema) {
            await d.execute(sql);
          }
        },
        onUpgrade: (d, from, _) async {
          if (from < 2) await d.execute('ALTER TABLE runs ADD COLUMN attempts INTEGER NOT NULL DEFAULT 1');
          if (from < 3) {
            for (final sql in _series) {
              await d.execute(sql);
            }
          }
        },
      )));

  /// Versão das tabelas. Ao aumentar, acrescente o passo em onUpgrade e um teste com o banco antigo.
  static const schema = 3;

  /// Guarda uma cópia antes de abrir: uma por semana, e sempre que as tabelas vão mudar.
  static void backUp(String path) {
    final f = File(path);
    if (!f.existsSync() || f.lengthSync() < 100) return;
    final h = f.openSync()..setPositionSync(60), b = h.readSync(4);
    h.closeSync();
    final version = b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3], base = path.replaceFirst(RegExp(r'\.db$'), ''), copy = File('$base-copia.db');
    if (version > 0 && version < schema) f.copySync('$base-antes-da-versao-$schema.db');
    if (!copy.existsSync() || DateTime.now().difference(copy.lastModifiedSync()).inDays >= 7) {
      f.copySync('${copy.path}.novo');
      File('${copy.path}.novo').renameSync(copy.path);
    }
  }

  static const _schema = [
    'CREATE TABLE projects(id TEXT PRIMARY KEY, title TEXT NOT NULL, draft TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)',
    '''CREATE TABLE messages(id TEXT PRIMARY KEY, project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE, role TEXT NOT NULL,
       content TEXT NOT NULL, draft TEXT, task_id TEXT, created_at INTEGER NOT NULL)''',
    '''CREATE TABLE videos(id TEXT PRIMARY KEY, title TEXT NOT NULL, project_id TEXT NOT NULL, duration_ms INTEGER NOT NULL, width INTEGER NOT NULL, height INTEGER NOT NULL,
       model TEXT NOT NULL, params TEXT NOT NULL, size INTEGER NOT NULL, took_s INTEGER NOT NULL, created_at INTEGER NOT NULL)''',
    'CREATE TABLE tasks(id TEXT PRIMARY KEY, project_id TEXT NOT NULL, status TEXT NOT NULL, error TEXT NOT NULL, request TEXT NOT NULL, created_at INTEGER NOT NULL)',
    '''CREATE TABLE plans(id TEXT PRIMARY KEY, theme TEXT NOT NULL, day TEXT NOT NULL, minute INTEGER NOT NULL, repeat TEXT NOT NULL, ready INTEGER NOT NULL,
       scenes INTEGER NOT NULL, options TEXT NOT NULL, created_at INTEGER NOT NULL)''',
    '''CREATE TABLE runs(plan_id TEXT NOT NULL REFERENCES plans(id) ON DELETE CASCADE, day TEXT NOT NULL, status TEXT NOT NULL, project_id TEXT NOT NULL, video_id TEXT NOT NULL,
       error TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(plan_id, day))''',
    'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    'CREATE INDEX messages_project ON messages(project_id, created_at)',
    ..._series,
  ];

  static const _series = [
    'CREATE TABLE series(id TEXT PRIMARY KEY, name TEXT NOT NULL, about TEXT NOT NULL, style TEXT NOT NULL, shape TEXT NOT NULL, created_at INTEGER NOT NULL)',
    '''CREATE TABLE characters(id TEXT PRIMARY KEY, owner TEXT NOT NULL, name TEXT NOT NULL, look TEXT NOT NULL, look_prompt TEXT NOT NULL, voice TEXT NOT NULL,
       voice_prompt TEXT NOT NULL, seed INTEGER NOT NULL, created_at INTEGER NOT NULL)''',
  ];

  static const closedMidway = 'O aplicativo foi fechado durante a criação.';

  /// Arruma o que ficou da execução anterior. O vídeo do calendário interrompido é tentado de novo uma vez; se cair outra, espera a pessoa.
  Future<void> cleanUp() async {
    await db.update('tasks', {'status': 'failed', 'error': closedMidway}, where: "status = 'generating'");
    await db.update('runs', {'status': 'failed', 'error': 'O computador ou o aplicativo fechou no meio da criação, duas vezes seguidas. Parei de insistir. Toque em Tentar de novo quando quiser.'}, where: "status = 'running' AND attempts >= 2");
    await db.update('runs', {'status': 'retry'}, where: "status = 'running'");
  }

  Future<Map<String, String>> settings() async => {for (final r in await db.query('settings')) r['key'] as String: r['value'] as String};
  Future<void> setSetting(String key, String value) => db.insert('settings', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);

  // --- conversas ---
  Future<List<Project>> projects() async => (await db.query('projects', orderBy: 'updated_at DESC')).map(Project.fromRow).toList();
  Future<Project?> project(String id) async => (await db.query('projects', where: 'id = ?', whereArgs: [id])).map(Project.fromRow).firstOrNull;
  Future<String> createProject(String title) async {
    final id = newId(), now = nowMs();
    await db.insert('projects', {'id': id, 'title': title, 'draft': '{}', 'created_at': now, 'updated_at': now});
    _changed();
    return id;
  }

  Future<void> saveDraft(String id, Draft d) async {
    await db.update('projects', {'draft': jsonEncode(d.toJson()), 'updated_at': nowMs(), if (d.title.isNotEmpty) 'title': d.title}, where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  /// Apaga a conversa. Os vídeos dela continuam em Meus vídeos.
  Future<void> deleteProject(String id) async {
    await db.delete('projects', where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  Future<List<ChatMessage>> messages(String projectId) async => (await db.query('messages', where: 'project_id = ?', whereArgs: [projectId], orderBy: 'created_at, rowid')).map(ChatMessage.fromRow).toList();
  Future<void> addMessage(String projectId, String role, String content, {Draft? draft, String? taskId}) async {
    await db.insert('messages', {'id': newId(), 'project_id': projectId, 'role': role, 'content': content, 'task_id': taskId, 'draft': draft == null ? null : jsonEncode(draft.toJson()), 'created_at': nowMs()});
    _changed();
  }

  /// Atualiza o cartão mais recente da conversa.
  Future<void> updateLastDraft(String projectId, Draft d) async {
    await db.rawUpdate('UPDATE messages SET draft = ? WHERE id = (SELECT id FROM messages WHERE project_id = ? AND draft IS NOT NULL ORDER BY created_at DESC, rowid DESC LIMIT 1)', [jsonEncode(d.toJson()), projectId]);
    await saveDraft(projectId, d);
  }

  Future<void> clearErrors(String projectId) => db.delete('messages', where: "project_id = ? AND role IN ('error', 'model')", whereArgs: [projectId]);

  // --- vídeos ---
  Future<List<Film>> videos() async => (await db.query('videos', orderBy: 'created_at DESC')).map(Film.fromRow).toList();
  Future<Film?> video(String id) async => (await db.query('videos', where: 'id = ?', whereArgs: [id])).map(Film.fromRow).firstOrNull;
  Future<void> insertVideo(Film v) async {
    await db.insert('videos', v.toRow());
    _changed();
  }

  Future<void> renameVideo(String id, String title) async {
    await db.update('videos', {'title': title}, where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  Future<void> removeVideo(String id) async {
    await db.delete('videos', where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  /// Pastas que têm dono: vídeos prontos e criações que pararam há menos de 30 dias e ainda podem continuar.
  Future<Set<String>> folders() async => {
        for (final r in await db.query('videos', columns: ['id'])) r['id'] as String,
        for (final r in await db.rawQuery("SELECT id FROM tasks WHERE status IN ('failed', 'cancelled') AND created_at > ? AND project_id IN (SELECT id FROM projects)", [nowMs() - 30 * 86400000])) r['id'] as String,
      };

  // --- gerações ---
  Future<List<GenTask>> tasks() async => (await db.query('tasks', orderBy: 'created_at DESC')).map(GenTask.fromRow).toList();
  Future<void> saveTask(GenTask t) async {
    await db.insert('tasks', t.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
    _changed();
  }

  Future<void> updateTask(String id, String status, [String error = '']) async {
    await db.update('tasks', {'status': status, 'error': error}, where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  // --- séries e elenco ---
  Future<List<Series>> allSeries() async => (await db.query('series', orderBy: 'created_at DESC')).map(Series.fromRow).toList();
  Future<Series?> series(String id) async => (await db.query('series', where: 'id = ?', whereArgs: [id])).map(Series.fromRow).firstOrNull;
  Future<void> saveSeries(Series s) async {
    await db.insert('series', s.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
    _changed();
  }

  /// Apaga a série e o elenco dela. Os episódios continuam em Meus vídeos.
  Future<void> deleteSeries(String id) async {
    await db.delete('series', where: 'id = ?', whereArgs: [id]);
    await db.delete('characters', where: 'owner = ?', whereArgs: [id]);
    _changed();
  }

  Future<List<Character>> characters([String? owner]) async => (await db.query('characters', where: owner == null ? null : 'owner = ?', whereArgs: owner == null ? null : [owner], orderBy: 'created_at, rowid')).map(Character.fromJson).toList();
  Future<void> saveCharacter(Character c) async {
    await db.insert('characters', c.toJson(), conflictAlgorithm: ConflictAlgorithm.replace);
    _changed();
  }

  Future<void> deleteCharacter(String id) async {
    await db.delete('characters', where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  // --- calendário ---
  Future<List<Plan>> plans() async => (await db.query('plans', orderBy: 'day, minute, created_at')).map(Plan.fromRow).toList();
  Future<List<Run>> runs() async => (await db.query('runs')).map(Run.fromRow).toList();

  /// Insere ou altera. O que já foi criado continua ligado ao tema.
  Future<void> savePlans(List<Plan> list) async {
    await db.transaction((t) async {
      for (final p in list) {
        if (await t.update('plans', p.toRow(), where: 'id = ?', whereArgs: [p.id]) == 0) await t.insert('plans', p.toRow());
      }
    });
    _changed();
  }

  Future<void> deletePlan(String id) async {
    await db.delete('plans', where: 'id = ?', whereArgs: [id]);
    _changed();
  }

  Future<void> saveRun(Run r) async {
    await db.insert('runs', r.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
    _changed();
  }

  Future<void> deleteRun(String planId, String day) async {
    await db.delete('runs', where: 'plan_id = ? AND day = ?', whereArgs: [planId, day]);
    _changed();
  }
}
