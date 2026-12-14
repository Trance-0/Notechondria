from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [
        ('courses', '0007_course_color_hue'),
    ]

    operations = [
        migrations.AlterField(
            model_name='courseoperationlog',
            name='operation_type',
            field=models.CharField(choices=[('subscribe', 'Subscribe'), ('unsubscribe', 'Unsubscribe'), ('open', 'Open'), ('git_bind', 'Bind repository'), ('git_unlink', 'Unlink repository'), ('git_import', 'Import from repository'), ('git_sync', 'Sync to repository')], max_length=16),
        ),
    ]
