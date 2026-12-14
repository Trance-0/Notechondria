from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("creators", "0037_alter_creator_avatar_mirrored_from")]

    operations = [
        migrations.AddField(
            model_name="githubintegration",
            name="installation_verified",
            field=models.BooleanField(default=False),
        ),
    ]
