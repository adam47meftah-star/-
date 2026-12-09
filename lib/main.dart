import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'dart:io';
import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

void main() {
  runApp(const StandardLogbookApp());
}

// --- قاعدة البيانات المحلية ---
class DBHelper {
  static final DBHelper instance = DBHelper._init();
  static Database? _database;
  DBHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await openDatabase(
      join(await getDatabasesPath(), 'standard_logbook.db'),
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE students (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            full_name TEXT NOT NULL,
            class_name TEXT NOT NULL,
            level TEXT,
            birth_date TEXT,
            student_code TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE curriculum (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            level TEXT,
            unit_name TEXT,
            lesson_title TEXT NOT NULL,
            order_index INTEGER
          )
        ''');
        await db.execute('''
          CREATE TABLE daily_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            date TEXT NOT NULL,
            time_slot TEXT NOT NULL,
            class_name TEXT NOT NULL,
            activity_type TEXT NOT NULL,
            lesson_title TEXT NOT NULL,
            tools_used TEXT,
            notes TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE attendance (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            log_id INTEGER NOT NULL,
            student_id INTEGER NOT NULL,
            status TEXT NOT NULL,
            note TEXT,
            FOREIGN KEY (log_id) REFERENCES daily_logs (id) ON DELETE CASCADE,
            FOREIGN KEY (student_id) REFERENCES students (id) ON DELETE CASCADE
          )
        ''');
      },
    );
    return _database!;
  }

  Future<List<String>> getClasses() async {
    final db = await instance.database;
    final res = await db.rawQuery('SELECT DISTINCT class_name FROM students ORDER BY class_name');
    return res.map((e) => e['class_name'] as String).toList();
  }

  Future<List>> getStudentsByClass(String className) async {
    final db = await instance.database;
    return await db.query('students', where: 'class_name = ?', whereArgs: [className], orderBy: 'full_name ASC');
  }

  Future<List>> searchStudents(String query, {String? className}) async {
    final db = await instance.database;
    if (className != null && className.isNotEmpty && className != 'الكل') {
      return await db.query('students', where: 'full_name LIKE ? AND class_name = ?', whereArgs: ['%$query%', className], orderBy: 'full_name ASC');
    }
    return await db.query('students', where: 'full_name LIKE ?', whereArgs: ['%$query%'], orderBy: 'class_name ASC, full_name ASC');
  }

  Future<List>> getLessonsForClass(String className) async {
    final db = await instance.database;
    return await db.rawQuery('''
      SELECT c.*,
      (SELECT COUNT(*) FROM daily_logs d WHERE d.class_name = ? AND d.lesson_title = c.lesson_title) as is_done
      FROM curriculum c
      ORDER BY c.order_index ASC
    ''', [className]);
  }

  Future<List>> getAllLogs() async {
    final db = await instance.database;
    return await db.query('daily_logs', orderBy: 'id DESC');
  }
}

// --- تطبيق Flutter الرئيسي ---
class StandardLogbookApp extends StatelessWidget {
  const StandardLogbookApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'الكراس اليومي القياسي',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar', 'DZ'),
      supportedLocales: const [Locale('ar', 'DZ')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        useMaterial3: true,
      ),
      home: const HomeTabsScreen(),
    );
  }
}

class HomeTabsScreen extends StatefulWidget {
  const HomeTabsScreen({super.key});

  @override
  State<HomeTabsScreen> createState() => _HomeTabsScreenState();
}

class _HomeTabsScreenState extends State<HomeTabsScreen> {
  int _index = 0;
  final List<Widget> _pages = const [
    DailyLogTab(),
    StudentsTab(),
    ArchivePdfTab(),
    ImportExcelTab(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _pages[_index],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.edit_note), label: 'الكراس اليومي'),
          NavigationDestination(icon: Icon(Icons.groups), label: 'التلاميذ'),
          NavigationDestination(icon: Icon(Icons.picture_as_pdf), label: 'السجل وPDF'),
          NavigationDestination(icon: Icon(Icons.upload_file), label: 'استيراد Excel'),
        ],
      ),
    );
  }
}

// تبويب الكراس اليومي
class DailyLogTab extends StatefulWidget {
  const DailyLogTab({super.key});

  @override
  State<DailyLogTab> createState() => _DailyLogTabState();
}

class _DailyLogTabState extends State<DailyLogTab> {
  List<String> classes = [];
  String? selectedClass;
  String selectedActivity = 'درس نظري';
  String? selectedLesson;
  List> lessons = [];

  final _timeCtrl = TextEditingController(text: '08:00 - 09:00');
  final _notesCtrl = TextEditingController();

  final activities = const ['درس نظري', 'أعمال تطبيقية / مخبرية', 'تقويم تشخيصي', 'فرض محروس', 'تصحيح فرض', 'معالجة بيداغوجية'];

  @override
  void initState() {
    super.initState();
    _loadClasses();
  }

  Future<void> _loadClasses() async {
    final list = await DBHelper.instance.getClasses();
    setState(() {
      classes = list;
      if (classes.isNotEmpty && selectedClass == null) {
        selectedClass = classes.first;
        _loadLessons(selectedClass!);
      }
    });
  }

  Future<void> _loadLessons(String className) async {
    final data = await DBHelper.instance.getLessonsForClass(className);
    setState(() {
      lessons = data;
      selectedLesson = null;
    });
  }

  Future<void> _saveLog() async {
    if (selectedClass == null || selectedLesson == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('اختر القسم وعنوان الدرس أولاً')));
      return;
    }

    final db = await DBHelper.instance.database;
    final logId = await db.insert('daily_logs', {
      'date': DateTime.now().toIso8601String().split('T').first,
      'time_slot': _timeCtrl.text.trim(),
      'class_name': selectedClass,
      'activity_type': selectedActivity,
      'lesson_title': selectedLesson!,
      'notes': _notesCtrl.text.trim(),
    });

    _notesCtrl.clear();
    _loadLessons(selectedClass!);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('تم حفظ الحصة في الكراس اليومي'),
        action: SnackBarAction(
          label: 'الغيابات',
          onPressed: () => _openAttendanceSheet(logId, selectedClass!),
        ),
      ),
    );
  }

  Future<void> _openAttendanceSheet(int logId, String className) async {
    final students = await DBHelper.instance.getStudentsByClass(className);
    final Map<int, String> statusMap = {for (var s in students) s['id'] as int: 'حاضر'};

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.75,
            child: Column(
              children: [
                Text('غيابات قسم: $className', style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.builder(
                    itemCount: students.length,
                    itemBuilder: (_, i) {
                      final st = students[i];
                      final id = st['id'] as int;
                      return ListTile(
                        title: Text(st['full_name']),
                        trailing: DropdownButton<String>(
                          value: statusMap[id],
                          items: const ['حاضر', 'غائب', 'متأخر', 'بدون أدوات']
                              .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                              .toList(),
                          onChanged: (val) => setSheetState(() => statusMap[id] = val!),
                        ),
                      );
                    },
                  ),
                ),
                FilledButton(
                  onPressed: () async {
                    final db = await DBHelper.instance.database;
                    for (final entry in statusMap.entries) {
                      await db.insert('attendance', {'log_id': logId, 'student_id': entry.key, 'status': entry.value});
                    }
                    Navigator.pop(ctx);
                  },
                  child: const Text('حفظ قائمة الغيابات'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الكراس اليومي القياسي')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            value: selectedClass,
            decoration: const InputDecoration(labelText: 'القسم', border: OutlineInputBorder()),
            items: classes.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
            onChanged: (v) {
              setState(() => selectedClass = v);
              if (v != null) _loadLessons(v);
            },
          ),
          const SizedBox(height: 14),
          TextFormField(controller: _timeCtrl, decoration: const InputDecoration(labelText: 'الحصة الزمنية', border: OutlineInputBorder())),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            value: selectedActivity,
            decoration: const InputDecoration(labelText: 'نوع النشاط', border: OutlineInputBorder()),
            items: activities.map((a) => DropdownMenuItem(value: a, child: Text(a))).toList(),
            onChanged: (v) => setState(() => selectedActivity = v!),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            isExpanded: true,
            value: selectedLesson,
            decoration: const InputDecoration(labelText: 'عنوان الدرس (التوزيع السنوي)', border: OutlineInputBorder()),
            items: lessons.map((l) {
              final isDone = (l['is_done'] as int) > 0;
              return DropdownMenuItem<String>(
                value: l['lesson_title'],
                child: Row(
                  children: [
                    Icon(isDone ? Icons.check_circle : Icons.radio_button_unchecked, color: isDone ? Colors.green : Colors.grey, size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text(l['lesson_title'], overflow: TextOverflow.ellipsis)),
                  ],
                ),
              );
            }).toList(),
            onChanged: (v) => setState(() => selectedLesson = v),
          ),
          const SizedBox(height: 14),
          TextFormField(controller: _notesCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'الملاحظات والوسائل', border: OutlineInputBorder())),
          const SizedBox(height: 20),
          FilledButton.icon(onPressed: _saveLog, icon: const Icon(Icons.save), label: const Text('حفظ الحصة')),
        ],
      ),
    );
  }
}

// تبويب التلاميذ
class StudentsTab extends StatefulWidget {
  const StudentsTab({super.key});
  @override
  State<StudentsTab> createState() => _StudentsTabState();
}

class _StudentsTabState extends State<StudentsTab> {
  List<String> classes = ['الكل'];
  String selectedClass = 'الكل';
  String query = '';
  List> students = [];

  @override
  void initState() {
    super.initState();
    _initData();
  }

  Future<void> _initData() async {
    final cls = await DBHelper.instance.getClasses();
    setState(() => classes = ['الكل', ...cls]);
    _runSearch();
  }

  Future<void> _runSearch() async {
    final res = await DBHelper.instance.searchStudents(query, className: selectedClass);
    setState(() => students = res);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('التلاميذ والأقسام')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (v) { query = v; _runSearch(); },
                    decoration: const InputDecoration(hintText: 'بحث بالاسم...', prefixIcon: Icon(Icons.search), border: OutlineInputBorder()),
                  ),
                ),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: selectedClass,
                  items: classes.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                  onChanged: (v) { if (v != null) { selectedClass = v; _runSearch(); } },
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: students.length,
              itemBuilder: (_, i) {
                final s = students[i];
                return ListTile(
                  leading: CircleAvatar(child: Text('${i + 1}')),
                  title: Text(s['full_name']),
                  subtitle: Text('القسم: ${s['class_name']}  |  الميلاد: ${s['birth_date'] ?? ''}'),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// تبويب الأرشيف وتصدير PDF
class ArchivePdfTab extends StatefulWidget {
  const ArchivePdfTab({super.key});
  @override
  State<ArchivePdfTab> createState() => _ArchivePdfTabState();
}

class _ArchivePdfTabState extends State<ArchivePdfTab> {
  List> logs = [];

  @override
  void initState() { super.initState(); _loadLogs(); }
  Future<void> _loadLogs() async {
    final data = await DBHelper.instance.getAllLogs();
    setState(() => logs = data);
  }

  Future<void> _exportPdf() async {
    final font = await PdfGoogleFonts.cairoRegular();
    final boldFont = await PdfGoogleFonts.cairoBold();
    final pdf = pw.Document();

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        textDirection: pw.TextDirection.rtl,
        theme: pw.ThemeData.withFont(base: font, bold: boldFont),
        build: (context) => [
          pw.Header(level: 0, child: pw.Text('الكراس اليومي - تقرير الحصص', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold))),
          pw.TableHelper.fromTextArray(
            headers: ['التاريخ', 'التوقيت', 'القسم', 'النشاط', 'عنوان الدرس', 'الملاحظات'],
            data: logs.map((r) => [r['date'], r['time_slot'], r['class_name'], r['activity_type'], r['lesson_title'], r['notes'] ?? '']).toList(),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );
    await Printing.layoutPdf(onLayout: (format) async => pdf.save());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('سجل الكراس اليومي'),
        actions: [
          IconButton(icon: const Icon(Icons.picture_as_pdf), onPressed: logs.isEmpty ? null : _exportPdf),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loadLogs),
        ],
      ),
      body: ListView.builder(
        itemCount: logs.length,
        itemBuilder: (_, i) {
          final item = logs[i];
          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: ListTile(
              title: Text(item['lesson_title']),
              subtitle: Text('${item['date']} | ${item['time_slot']} | ${item['class_name']} | ${item['activity_type']}'),
            ),
          );
        },
      ),
    );
  }
}

// تبويب استيراد Excel
class ImportExcelTab extends StatelessWidget {
  const ImportExcelTab({super.key});

  Future<int> _importRaqmana() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'xls']);
    if (res == null) return 0;
    final bytes = File(res.files.single.path!).readAsBytesSync();
    final excel = Excel.decodeBytes(bytes);
    final db = await DBHelper.instance.database;
    int count = 0;
    for (var table in excel.tables.keys) {
      final sheet = excel.tables[table]!;
      for (int i = 1; i < sheet.maxRows; i++) {
        final row = sheet.row(i);
        if (row.isEmpty || row[0]?.value == null || row[1]?.value == null) continue;
        await db.insert('students', {
          'class_name': row[0]!.value.toString().trim(),
          'full_name': row[1]!.value.toString().trim(),
          'birth_date': row.length > 2 ? row[2]?.value?.toString().trim() : '',
        });
        count++;
      }
      break;
    }
    return count;
  }

  Future<int> _importCurriculum() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'xls']);
    if (res == null) return 0;
    final bytes = File(res.files.single.path!).readAsBytesSync();
    final excel = Excel.decodeBytes(bytes);
    final db = await DBHelper.instance.database;
    int count = 0;
    for (var table in excel.tables.keys) {
      final sheet = excel.tables[table]!;
      for (int i = 1; i < sheet.maxRows; i++) {
        final row = sheet.row(i);
        if (row.isEmpty || row[2]?.value == null) continue;
        await db.insert('curriculum', {
          'level': row[0]?.value?.toString().trim() ?? '',
          'unit_name': row[1]?.value?.toString().trim() ?? '',
          'lesson_title': row[2]!.value.toString().trim(),
          'order_index': i,
        });
        count++;
      }
      break;
    }
    return count;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('استيراد ملفات Excel')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.group_add),
              label: const Text('رفع ملف الرقمنة (الأقسام والتلاميذ)'),
              onPressed: () async {
                int c = await _importRaqmana();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم استيراد $c تلميذ')));
              },
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              icon: const Icon(Icons.menu_book),
              label: const Text('رفع ملف التوزيع السنوي للدروس'),
              onPressed: () async {
                int c = await _importCurriculum();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم استيراد $c درس')));
              },
            ),
          ],
        ),
      ),
    );
  }
}
