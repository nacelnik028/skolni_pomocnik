import 'dart:io';

import 'package:skolni_planovac/core/models.dart';
import 'package:skolni_planovac/core/schedule.dart';
import 'package:skolni_planovac/core/subjects.dart';

Schedule loadSchedule() =>
    Schedule.fromJsonString(File('assets/rozvrh.json').readAsStringSync());

SubjectDictionary loadDict() =>
    SubjectDictionary.fromJsonString(File('assets/predmety.json').readAsStringSync());

ParsedItem item(String? subject, WhenSpec when,
        {ItemType type = ItemType.test,
        List<String> unclear = const [],
        String? teacher}) =>
    ParsedItem(
      subject: subject,
      teacher: teacher,
      type: type,
      title: '',
      description: '',
      when: when,
      unclear: unclear,
    );
