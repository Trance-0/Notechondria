from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [
        ('creators', '0036_creator_avatar_mirrored_from'),
    ]

    operations = [
        migrations.AlterField(
            model_name='creator',
            name='avatar_mirrored_from',
            field=models.URLField(blank=True, default='', help_text="Source URL of the last Casdoor avatar mirrored into `image` (0.1.184). Casdoor serves avatars WITHOUT CORS headers, which Flutter web's renderer refuses cross-origin — login copies the bytes into our own storage (proper CORS); this records which URL the copy came from so the mirror is idempotent per avatar change.", max_length=512),
        ),
    ]
