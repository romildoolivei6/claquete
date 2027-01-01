import 'dart:convert';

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
        version: 1, singleInstance: factory == null,
        onConfigure: (d) => d.execute('PRAGMA foreign_keys = ON'),
        onCreate: (d, _) async {
          for (final sql in _schema) {
            await d.execute(sql);
          }
        },
      )));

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
       error TEXT NOT NULL, PRIMARY KEY(plan_id, day))''',
    'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    'CREATE INDEX messages_project ON messages(project_id, created_at)',
  ];

  /// Arruma o que ficou da execução anterior. O vídeo do calendário interrompido é tentado de novo.
  Future<void> cleanUp() async {
    await db.update('tasks', {'status': 'failed', 'error': 'O aplicativo foi fechado durante a criação.'}, where: "status = 'generating'");
    await db.delete('runs', where: "status = 'running'");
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
  Future<List<Video>> videos() async => (await db.query('videos', orderBy: 'created_at DESC')).map(Video.fromRow).toList();
  Future<Video?> video(String id) async => (await db.query('videos', where: 'id = ?', whereArgs: [id])).map(Video.fromRow).firstOrNull;
  Future<void> insertVideo(Video v) async {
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
