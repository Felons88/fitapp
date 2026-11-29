enum WeightUnit { kg, lb }

const _lbPerKg = 2.2046226218;

double convertWeight(double v, WeightUnit from, WeightUnit to) {
  if (from == to) return v;
  final out = from == WeightUnit.kg ? v * _lbPerKg : v / _lbPerKg;
  return (out * 2).round() / 2; // plate-friendly 0.5 rounding
}

class SetEntry {
  const SetEntry({required this.index, required this.weight, required this.reps, this.confirmed = false});
  final int index;
  final double weight;
  final int reps;
  final bool confirmed;

  SetEntry copyWith({double? weight, int? reps, bool? confirmed}) =>
      SetEntry(index: index, weight: weight ?? this.weight, reps: reps ?? this.reps, confirmed: confirmed ?? this.confirmed);
}

/// Local, immutable workout-draft state machine. Persistence/sync arrives with the offline journal (P03).
class ExerciseDraft {
  ExerciseDraft({required this.name, required this.unit, required List<SetEntry> sets, this.undoStack = const []}) : sets = List.unmodifiable(sets);
  final String name;
  final WeightUnit unit;
  final List<SetEntry> sets;
  final List<List<SetEntry>> undoStack;

  int get confirmedCount => sets.where((s) => s.confirmed).length;
  double get progress => sets.isEmpty ? 0 : confirmedCount / sets.length;
  double get volume => sets.where((s) => s.confirmed).fold(0.0, (a, s) => a + s.weight * s.reps);

  ExerciseDraft _next(List<SetEntry> s) => ExerciseDraft(name: name, unit: unit, sets: s, undoStack: [...undoStack, sets]);

  ExerciseDraft adjustWeight(int i, double delta) {
    final s = sets[i];
    final w = (s.weight + delta).clamp(0, 1000).toDouble();
    return _next([...sets]..[i] = s.copyWith(weight: w));
  }

  ExerciseDraft adjustReps(int i, int delta) {
    final s = sets[i];
    return _next([...sets]..[i] = s.copyWith(reps: (s.reps + delta).clamp(0, 500)));
  }

  ExerciseDraft toggleConfirm(int i) => _next([...sets]..[i] = sets[i].copyWith(confirmed: !sets[i].confirmed));

  bool get canUndo => undoStack.isNotEmpty;
  ExerciseDraft undo() => canUndo ? ExerciseDraft(name: name, unit: unit, sets: undoStack.last, undoStack: undoStack.sublist(0, undoStack.length - 1)) : this;

  ExerciseDraft switchUnit(WeightUnit to) => to == unit
      ? this
      : ExerciseDraft(name: name, unit: to, sets: [for (final s in sets) s.copyWith(weight: convertWeight(s.weight, unit, to))]);
}
