<?php

use App\Exports\StudentTemplateExport;
use App\Models\User;
use Maatwebsite\Excel\Concerns\Export;
use Maatwebsite\Excel\Events\AfterSheet;
use Maatwebsite\Excel\Facades\Excel;
use PhpOffice\PhpSpreadsheet\Spreadsheet;
use PhpOffice\PhpSpreadsheet\Worksheet\Worksheet;

it('implements the marker export interface required by Excel::download', function () {
    // `Excel::download()` type-hints the `Export` marker interface. Exports that
    // only use With* concerns (no From*) must implement it explicitly.
    expect(new StudentTemplateExport)->toBeInstanceOf(Export::class);
});

it('declares a styles return type compatible with the WithStyles interface', function () {
    $method = new ReflectionMethod(StudentTemplateExport::class, 'styles');

    // Maatwebsite declares `?array` on some versions and nothing on others,
    // so the implementation must always narrow it to `array` to stay compatible.
    expect($method->hasReturnType())->toBeTrue()
        ->and($method->getReturnType()->getName())->toBe('array');
});

it('has correct title, headings and column widths', function () {
    $export = new StudentTemplateExport;

    expect($export->title())->toBe('Template Impor Siswa')
        ->and($export->headings())->toHaveCount(4)
        ->and($export->columnWidths())->toBe([
            'A' => 30,
            'B' => 20,
            'C' => 30,
            'D' => 80,
        ]);
});

it('applies bold styling to the heading row', function () {
    $export = new StudentTemplateExport;

    expect($export->styles(new Worksheet(new Spreadsheet)))->toBe([
        1 => ['font' => ['bold' => true]],
    ]);
});

it('registers an after sheet listener', function () {
    $export = new StudentTemplateExport;

    expect($export->registerEvents())->toHaveKey(AfterSheet::class);
});

it('can be downloaded by an authenticated user', function () {
    $this->actingAs(User::factory()->create());

    Excel::fake();

    $this->get(route('dashboard.students.download-template'))
        ->assertOk();

    Excel::assertDownloaded('template-impor-siswa.xlsx');
});
